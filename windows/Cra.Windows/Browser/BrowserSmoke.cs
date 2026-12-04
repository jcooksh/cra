using System.IO;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using Microsoft.Web.WebView2.Core;

namespace Cra.Windows.Browser;

internal static class BrowserSmoke
{
    private static readonly TimeSpan Timeout = TimeSpan.FromSeconds(20);

    public static async Task<Dictionary<string, object>> RunAsync(string scratchDirectory)
    {
        using var fixture = new BrowserFixture();
        var root = Path.Combine(scratchDirectory, "browser-smoke-" + Guid.NewGuid().ToString("N"));
        var profiles = Path.Combine(root, "Profiles");
        var downloads = Path.Combine(root, "Downloads");
        Directory.CreateDirectory(downloads);

        var grid = new Grid();
        var window = new Window { Content = grid, Title = "Cra browser test", Width = 900, Height = 700 };
        var pages = new List<BrowserPage>();
        window.Show();

        BrowserPage AttachPage(string profile, bool privateWindow = false, TrackerBlocklist? blocklist = null)
        {
            var page = blocklist is null
                ? new BrowserPage(profiles, profile, privateWindow)
                : new BrowserPage(profiles, profile, privateWindow, blocklist);
            var column = grid.ColumnDefinitions.Count;
            grid.ColumnDefinitions.Add(new ColumnDefinition());
            Grid.SetColumn(page.View, column);
            grid.Children.Add(page.View);
            pages.Add(page);
            return page;
        }

        var result = new Dictionary<string, object>();
        try
        {
            var page = AttachPage("Default");
            await LoadAsync(page, () => page.NavigateAsync(fixture.Url("/")));
            Require(page.Title == "Cra fixture one", "The first page title did not reach the shell.");
            Require(page.View.CoreWebView2 is { Settings.AreHostObjectsAllowed: false, Settings.IsWebMessageEnabled: false },
                "Page content can access an app bridge.");
            result["runtime"] = page.EngineVersion ?? "Unknown";
            result["navigationAndBridgeIsolation"] = true;

            await LoadAsync(page, () => page.NavigateAsync(fixture.Url("/next")));
            Require(page.Title == "Cra fixture two" && page.CanGoBack, "The second page did not enter history.");
            await LoadAsync(page, () => Run(page.Back));
            Require(page.Title == "Cra fixture one" && page.CanGoForward, "Back did not restore the first page.");
            await LoadAsync(page, () => Run(page.Forward));
            Require(page.Title == "Cra fixture two", "Forward did not restore the second page.");
            await LoadAsync(page, () => Run(page.Back));
            result["backAndForward"] = true;

            var blockedAddress = fixture.Url("/next?blocked");
            var intercepted = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            page.ShouldCancelNavigation = address =>
            {
                if (address != blockedAddress)
                    return false;

                intercepted.TrySetResult();
                return true;
            };
            await page.NavigateAsync(blockedAddress).WaitAsync(Timeout);
            await intercepted.Task.WaitAsync(Timeout);
            Require(page.Url == fixture.Url("/"), "The canceled navigation left its original page.");
            page.ShouldCancelNavigation = null;
            result["navigationInterception"] = true;

            var peekAddress = fixture.Url("/next?peek");
            var peeked = new TaskCompletionSource<string>(TaskCreationOptions.RunContinuationsAsynchronously);
            page.ShouldPeekLink = address => address == peekAddress;
            page.OpenPeek = address => peeked.TrySetResult(address);
            await LoadAsync(page, () => page.NavigateAsync(peekAddress));
            Require(!peeked.Task.IsCompleted, "A typed address unexpectedly opened in Peek.");
            await LoadAsync(page, () => Run(page.Back));
            await LoadAsync(page, () => ClickAsync(page, "peek-redirect"));
            Require(page.Url == peekAddress && !peeked.Task.IsCompleted, "A redirect unexpectedly opened in Peek.");
            await LoadAsync(page, () => Run(page.Back));
            await ClickAsync(page, "peek").WaitAsync(Timeout);
            Require(await peeked.Task.WaitAsync(Timeout) == peekAddress && page.Url == fixture.Url("/"),
                "The clicked Peek link navigated its original page.");
            page.ShouldPeekLink = null;
            page.OpenPeek = null;
            result["peekLinkRouting"] = true;

            var screenshot = await page.CaptureAsync().WaitAsync(Timeout);
            Require(screenshot.AsSpan().StartsWith(new byte[] { 137, 80, 78, 71, 13, 10, 26, 10 }),
                "Page capture did not produce a PNG.");
            await File.WriteAllBytesAsync(Path.Combine(root, "page.png"), screenshot);
            result["pngCapture"] = true;

            var popup = new TaskCompletionSource<BrowserPage>(TaskCreationOptions.RunContinuationsAsynchronously);
            var popupLoaded = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
            page.OpenPopupAsync = (_, requestedUrl) =>
            {
                Require(requestedUrl == fixture.Url("/popup"), "The popup address changed before opening.");
                var popupPage = AttachPage("Default");
                popupPage.NavigationFinished += (_, args) => popupLoaded.TrySetResult(args.IsSuccess);
                popup.TrySetResult(popupPage);
                return Task.FromResult<BrowserPage?>(popupPage);
            };
            await ClickAsync(page, "popup").WaitAsync(Timeout);
            var popupPage = await popup.Task.WaitAsync(Timeout);
            Require(await popupLoaded.Task.WaitAsync(Timeout), "The popup navigation failed.");
            Require(await popupPage.ExecuteScriptAsync("Boolean(window.opener)").WaitAsync(Timeout) == "true",
                "The popup lost its original opener.");
            result["popupOpener"] = true;

            const string storageScript = "localStorage.getItem('cra-fixture')";
            await page.ExecuteScriptAsync("localStorage.setItem('cra-fixture', 'original')").WaitAsync(Timeout);
            Require(await popupPage.ExecuteScriptAsync(storageScript).WaitAsync(Timeout) == "\"original\"",
                "Two pages in one profile did not share site data.");
            var separate = AttachPage("Other");
            await LoadAsync(separate, () => separate.NavigateAsync(fixture.Url("/")));
            Require(await separate.ExecuteScriptAsync(storageScript).WaitAsync(Timeout) == "null",
                "Site data leaked across profiles.");
            var privatePage = AttachPage("Default", privateWindow: true);
            await LoadAsync(privatePage, () => privatePage.NavigateAsync(fixture.Url("/")));
            Require(privatePage.View.CoreWebView2!.Profile.IsInPrivateModeEnabled,
                "The engine did not start in private mode.");
            Require(await privatePage.ExecuteScriptAsync(storageScript).WaitAsync(Timeout) == "null",
                "Private browsing could read the regular profile's site data.");
            await privatePage.ExecuteScriptAsync("localStorage.setItem('cra-fixture', 'private')").WaitAsync(Timeout);
            Require(await page.ExecuteScriptAsync(storageScript).WaitAsync(Timeout) == "\"original\"",
                "Private browsing overwrote the regular profile's site data.");
            result["profileIsolation"] = true;

            await page.SetDownloadFolderAsync(downloads).WaitAsync(Timeout);
            var downloadStarted = new TaskCompletionSource<BrowserDownload>(TaskCreationOptions.RunContinuationsAsynchronously);
            page.DownloadStarted += (_, download) => downloadStarted.TrySetResult(download);
            await page.NavigateAsync(fixture.Url("/download")).WaitAsync(Timeout);
            var file = await downloadStarted.Task.WaitAsync(Timeout);
            using var wait = new CancellationTokenSource(Timeout);
            while (file.State == CoreWebView2DownloadState.InProgress)
                await Task.Delay(40, wait.Token);

            Require(file.State == CoreWebView2DownloadState.Completed, "The test download did not finish.");
            Require(StringComparer.OrdinalIgnoreCase.Equals(Path.GetDirectoryName(file.Path), downloads),
                "The test download left its scratch folder.");
            Require(await File.ReadAllTextAsync(file.Path, wait.Token) == "Cra fixture download\n",
                "The downloaded bytes differ from the fixture.");
            result["download"] = true;

            var extensionFolder = Path.Combine(root, "Extension");
            Directory.CreateDirectory(extensionFolder);
            await File.WriteAllTextAsync(Path.Combine(extensionFolder, "manifest.json"), """
                {
                  "manifest_version": 3,
                  "name": "Cra fixture extension",
                  "version": "1.0.0",
                  "content_scripts": [
                    { "matches": ["http://127.0.0.1/*"], "js": ["check.js"], "run_at": "document_end" }
                  ]
                }
                """);
            await File.WriteAllTextAsync(Path.Combine(extensionFolder, "check.js"),
                "document.documentElement.dataset.craSmokeExtension = 'loaded';");
            var extension = await page.AddExtensionAsync(extensionFolder).WaitAsync(Timeout);
            var extensions = await page.GetExtensionsAsync().WaitAsync(Timeout);
            Require(extension.IsEnabled && extensions.Any(loaded => loaded.Id == extension.Id),
                "The unpacked extension did not reach the browser profile.");
            await LoadAsync(page, () => page.NavigateAsync(fixture.Url("/next")));
            Require(await page.ExecuteScriptAsync("document.documentElement.dataset.craSmokeExtension").WaitAsync(Timeout)
                == "\"loaded\"", "The extension content script did not run in the page.");
            result["unpackedExtension"] = true;

            Require(!TrackerBlocklist.Bundled.Value.IsEmpty, "The shipped tracker list did not load.");
            var trackerPage = AttachPage("Trackers", blocklist: new TrackerBlocklist(["127.0.0.1"]));
            await LoadAsync(trackerPage, () => trackerPage.NavigateAsync(fixture.Url("/tracking?block", localhost: true)));
            Require(trackerPage.Title == "Tracker fixture" && fixture.TrackerRequests == 0,
                "A blocked third-party tracker reached the fixture server.");
            trackerPage.BlockThirdPartyTrackers = false;
            await LoadAsync(trackerPage, () => trackerPage.NavigateAsync(fixture.Url("/tracking?allow", localhost: true)));
            var allowedRequests = fixture.TrackerRequests;
            Require(trackerPage.Title == "Tracker loaded" && allowedRequests > 0,
                "Turning tracker blocking off did not let the request through.");
            trackerPage.BlockThirdPartyTrackers = true;
            await LoadAsync(trackerPage, () => trackerPage.NavigateAsync(fixture.Url("/tracking?first-party")));
            Require(trackerPage.Title == "Tracker loaded" && fixture.TrackerRequests > allowedRequests,
                "The blocker interfered with first-party resources on a listed host.");
            result["thirdPartyTrackerBlocking"] = true;
            return result;
        }
        finally
        {
            foreach (var page in pages)
                page.Dispose();

            window.Close();
        }
    }

    private static async Task LoadAsync(BrowserPage page, Func<Task> navigate)
    {
        var result = new TaskCompletionSource<CoreWebView2NavigationCompletedEventArgs>(TaskCreationOptions.RunContinuationsAsynchronously);
        void Completed(object? sender, CoreWebView2NavigationCompletedEventArgs args) => result.TrySetResult(args);

        page.NavigationFinished += Completed;
        try
        {
            await navigate().WaitAsync(Timeout);
            var loaded = await result.Task.WaitAsync(Timeout);
            Require(loaded.IsSuccess, $"The browser fixture returned {loaded.WebErrorStatus}.");
        }
        finally
        {
            page.NavigationFinished -= Completed;
        }
    }

    private static Task Run(Action action)
    {
        action();
        return Task.CompletedTask;
    }

    private static Task<string> ClickAsync(BrowserPage page, string id)
    {
        var parameters = JsonSerializer.Serialize(new
        {
            expression = $"document.getElementById({JsonSerializer.Serialize(id)}).click()",
            userGesture = true
        });
        return page.View.CoreWebView2!.CallDevToolsProtocolMethodAsync("Runtime.evaluate", parameters);
    }

    private static void Require(bool condition, string message)
    {
        if (!condition)
            throw new InvalidOperationException(message);
    }

    internal sealed class BrowserFixture : IDisposable
    {
        private readonly TcpListener listener = new(IPAddress.Loopback, 0);
        private readonly CancellationTokenSource stop = new();
        private int trackerRequests;
        public int TrackerRequests => Volatile.Read(ref trackerRequests);

        public BrowserFixture()
        {
            listener.Start();
            _ = ServeAsync(stop.Token);
        }

        public string Url(string path, bool localhost = false) =>
            $"http://{(localhost ? "localhost" : "127.0.0.1")}:{((IPEndPoint)listener.LocalEndpoint).Port}{path}";

        private async Task ServeAsync(CancellationToken cancellation)
        {
            try
            {
                while (!cancellation.IsCancellationRequested)
                {
                    var client = await listener.AcceptTcpClientAsync(cancellation).ConfigureAwait(false);
                    _ = RespondAsync(client, cancellation);
                }
            }
            catch (OperationCanceledException) when (cancellation.IsCancellationRequested)
            {
            }
            catch (SocketException) when (cancellation.IsCancellationRequested)
            {
            }
        }

        private async Task RespondAsync(TcpClient client, CancellationToken stop)
        {
            using (client)
            using (var request = CancellationTokenSource.CreateLinkedTokenSource(stop))
            {
                request.CancelAfter(TimeSpan.FromSeconds(5));
                try
                {
                    using var stream = client.GetStream();
                    using var reader = new StreamReader(stream, Encoding.ASCII, leaveOpen: true);
                    var start = (await reader.ReadLineAsync(request.Token).ConfigureAwait(false))?.Split(' ');
                    for (var index = 0; index < 64; index++)
                    {
                        var header = await reader.ReadLineAsync(request.Token).ConfigureAwait(false);
                        if (string.IsNullOrEmpty(header))
                            break;
                    }

                    var path = start?.Length > 1 ? start[1] : "";
                    var queryIndex = path.IndexOf('?');
                    var query = queryIndex < 0 ? "" : path[queryIndex..];
                    if (queryIndex >= 0)
                        path = path[..queryIndex];

                    if (path == "/peek-redirect")
                    {
                        const string redirect = "HTTP/1.1 302 Found\r\nLocation: /next?peek\r\nContent-Length: 0\r\nConnection: close\r\n\r\n";
                        await stream.WriteAsync(Encoding.ASCII.GetBytes(redirect), request.Token).ConfigureAwait(false);
                        return;
                    }

                    var document = path switch
                    {
                        "/" => "<title>Cra fixture one</title><button id=popup onclick=\"window.open('/popup')\">Open</button>"
                            + "<a id=peek href='/next?peek'>Peek</a><a id=peek-redirect href='/peek-redirect'>Redirect</a>",
                        "/next" => "<title>Cra fixture two</title><h1>Second page</h1>",
                        "/popup" => "<title>Cra fixture popup</title><h1>Popup</h1>",
                        "/download" => "Cra fixture download\n",
                        "/tracking" => $"<title>Tracker fixture</title><script src='{Url("/tracker.js" + query)}'></script>",
                        "/tracker.js" => "document.title = 'Tracker loaded';",
                        _ => ""
                    };
                    if (path == "/tracker.js")
                        Interlocked.Increment(ref trackerRequests);

                    var bytes = Encoding.UTF8.GetBytes(document);
                    var content = path switch
                    {
                        "/download" => "application/octet-stream\r\nContent-Disposition: attachment; filename=cra-fixture.txt",
                        "/tracker.js" => "application/javascript",
                        _ => "text/html; charset=utf-8"
                    };
                    var status = document.Length > 0 ? "200 OK" : "404 Not Found";
                    var headers = $"HTTP/1.1 {status}\r\nContent-Type: {content}\r\nContent-Length: {bytes.Length}\r\nConnection: close\r\n\r\n";
                    await stream.WriteAsync(Encoding.ASCII.GetBytes(headers), request.Token).ConfigureAwait(false);
                    await stream.WriteAsync(bytes, request.Token).ConfigureAwait(false);
                }
                catch (Exception exception) when (exception is IOException or OperationCanceledException)
                {
                }
            }
        }

        public void Dispose()
        {
            stop.Cancel();
            listener.Stop();
            stop.Dispose();
        }
    }
}
