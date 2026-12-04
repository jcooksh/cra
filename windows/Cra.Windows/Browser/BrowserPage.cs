using System.IO;
using System.Runtime.InteropServices;
using System.Text.Json;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.Wpf;

namespace Cra.Windows.Browser;

public sealed class BrowserPage : IDisposable
{
    private const string TrackerFilter = "*";
    private static readonly Dictionary<string, Task<CoreWebView2Environment>> Environments =
        new(StringComparer.OrdinalIgnoreCase);

    private readonly TrackerBlocklist trackerBlocklist;
    private Task? initialization;
    private CoreWebView2? core;
    private Uri? shellNavigation;
    private Uri? pendingNavigation;
    private Uri? currentDocument;
    private ulong navigationId;
    private long navigationRequest;
    private bool hasNavigated;
    private bool disposed;
    private bool muted;
    private bool engineExited;
    private bool blockThirdPartyTrackers = true;

    public BrowserPage(string userDataFolder, string profileName, bool isPrivate = false)
        : this(userDataFolder, profileName, isPrivate, TrackerBlocklist.Bundled.Value)
    {
    }

    internal BrowserPage(string userDataFolder, string profileName, bool isPrivate, TrackerBlocklist trackerBlocklist)
    {
        UserDataFolder = Path.GetFullPath(userDataFolder);
        ProfileName = profileName;
        IsPrivate = isPrivate;
        this.trackerBlocklist = trackerBlocklist;
        View = new WebView2();
        View.ZoomFactorChanged += BrowserChanged;
    }

    public WebView2 View { get; }
    public string UserDataFolder { get; }
    public string ProfileName { get; }
    public bool IsPrivate { get; }
    public string Url { get; private set; } = "about:blank";
    public string Title { get; private set; } = "";
    public bool IsLoading { get; private set; }
    public string? LastError { get; private set; }
    public bool CanGoBack => core?.CanGoBack ?? false;
    public bool CanGoForward => core?.CanGoForward ?? false;
    public bool IsAudible => core?.IsDocumentPlayingAudio ?? false;
    public string? EngineVersion => core?.Environment.BrowserVersionString;
    public string? FaviconUri => core?.FaviconUri;

    public bool BlockThirdPartyTrackers
    {
        get => blockThirdPartyTrackers;
        set
        {
            if (value == blockThirdPartyTrackers)
                return;

            blockThirdPartyTrackers = value;
            ConfigureTrackingFilter();
        }
    }

    public double ZoomFactor
    {
        get => View.ZoomFactor;
        set => View.ZoomFactor = Math.Clamp(value, 0.25, 5);
    }

    public bool IsMuted
    {
        get => core?.IsMuted ?? muted;
        set
        {
            muted = value;
            if (core is not null)
                core.IsMuted = value;
        }
    }

    public Func<string, bool>? ShouldCancelNavigation { get; set; }
    public Func<string, bool>? ShouldPeekLink { get; set; }
    public Action<string>? OpenPeek { get; set; }
    public Func<BrowserPage, string, Task<BrowserPage?>>? OpenPopupAsync { get; set; }
    public event EventHandler? Changed;
    public event EventHandler? WindowCloseRequested;
    public event EventHandler<CoreWebView2NavigationCompletedEventArgs>? NavigationFinished;
    public event EventHandler<BrowserDownload>? DownloadStarted;

    public Task InitializeAsync()
    {
        ObjectDisposedException.ThrowIf(disposed, this);
        if (engineExited)
            throw new InvalidOperationException("The browser engine closed unexpectedly. Reopen Cra to try again.");

        if (initialization is null || initialization.IsFaulted)
            initialization = InitializeCoreAsync();

        return initialization;
    }

    private async Task InitializeCoreAsync()
    {
        try
        {
            var environment = await EnvironmentForAsync(UserDataFolder);
            ObjectDisposedException.ThrowIf(disposed, this);

            var options = environment.CreateCoreWebView2ControllerOptions();
            options.ProfileName = ProfileName;
            options.IsInPrivateModeEnabled = IsPrivate;
            await View.EnsureCoreWebView2Async(environment, options);
            ObjectDisposedException.ThrowIf(disposed, this);

            core = View.CoreWebView2;
            core.Settings.AreHostObjectsAllowed = false;
            core.Settings.IsWebMessageEnabled = false;
            if (!IsPrivate)
                core.Profile.IsPasswordAutosaveEnabled = true;

            core.IsMuted = muted;
            core.SourceChanged += SourceChanged;
            core.DocumentTitleChanged += BrowserChanged;
            core.HistoryChanged += BrowserChanged;
            core.FaviconChanged += BrowserChanged;
            core.IsDocumentPlayingAudioChanged += BrowserChanged;
            core.IsMutedChanged += BrowserChanged;
            core.NavigationStarting += NavigationStarting;
            core.NavigationCompleted += NavigationCompleted;
            core.NewWindowRequested += NewWindowRequested;
            core.WindowCloseRequested += CloseRequested;
            core.DownloadStarting += DownloadStarting;
            core.ProcessFailed += ProcessFailed;
            core.WebResourceRequested += WebResourceRequested;
            if (blockThirdPartyTrackers)
                ConfigureTrackingFilter();

            LastError = null;
        }
        catch (Exception exception) when (!disposed)
        {
            LastError = exception is WebView2RuntimeNotFoundException
                ? "Microsoft Edge WebView2 Runtime is required to open pages in Cra."
                : exception.Message;
            NotifyChanged();
            throw;
        }
    }

    private static async Task<CoreWebView2Environment> EnvironmentForAsync(string folder)
    {
        Task<CoreWebView2Environment> task;
        lock (Environments)
        {
            if (!Environments.TryGetValue(folder, out task!))
            {
                task = CoreWebView2Environment.CreateAsync(userDataFolder: folder,
                    options: new CoreWebView2EnvironmentOptions { AreBrowserExtensionsEnabled = true });
                Environments.Add(folder, task);
            }
        }

        try
        {
            return await task;
        }
        catch
        {
            lock (Environments)
            {
                if (Environments.GetValueOrDefault(folder) == task)
                    Environments.Remove(folder);
            }

            throw;
        }
    }

    public async Task NavigateAsync(string url)
    {
        if (!IsAddress(url, allowFile: true))
            throw new ArgumentException("Enter an HTTP, HTTPS, or local file address.", nameof(url));

        var address = new Uri(url, UriKind.Absolute);

        var request = ++navigationRequest;
        await InitializeAsync();
        if (!disposed && request == navigationRequest)
        {
            hasNavigated = true;
            shellNavigation = address;
            core!.Navigate(address.AbsoluteUri);
        }
    }

    public void Back()
    {
        if (CanGoBack)
            core!.GoBack();
    }

    public void Forward()
    {
        if (CanGoForward)
            core!.GoForward();
    }

    public void Reload() => core?.Reload();

    public void Stop()
    {
        ++navigationRequest;
        core?.Stop();
    }

    public void ShowDevTools() => core?.OpenDevToolsWindow();

    public void ShowDownloads() => core?.OpenDefaultDownloadDialog();

    public void Print() => core?.ShowPrintUI(CoreWebView2PrintDialogKind.Browser);

    public async Task ShowFind()
    {
        await InitializeAsync();
        var options = core!.Environment.CreateFindOptions();
        options.FindTerm = string.Empty;
        await core.Find.StartAsync(options);
    }

    public async Task<byte[]> CaptureAsync()
    {
        await InitializeAsync();
        using var image = new MemoryStream();
        await core!.CapturePreviewAsync(CoreWebView2CapturePreviewImageFormat.Png, image);
        return image.ToArray();
    }

    public async Task<byte[]> GetFaviconAsync()
    {
        if (core is null || string.IsNullOrEmpty(core.FaviconUri))
            return [];

        using Stream icon = await core.GetFaviconAsync(CoreWebView2FaviconImageFormat.Png);
        using var image = new MemoryStream();
        await icon.CopyToAsync(image);
        return image.ToArray();
    }

    // Only trusted, app-initiated actions may pass script to these methods.
    public async Task<string> ExecuteScriptAsync(string script)
    {
        await InitializeAsync();
        return await core!.ExecuteScriptAsync(script);
    }

    public async Task<string> AddDocumentScriptAsync(string script)
    {
        await InitializeAsync();
        return await core!.AddScriptToExecuteOnDocumentCreatedAsync(script);
    }

    public void RemoveDocumentScript(string scriptId) => core?.RemoveScriptToExecuteOnDocumentCreated(scriptId);

    public async Task<bool> TogglePictureInPictureAsync()
    {
        await InitializeAsync();
        const string expression = """
            (async () => {
                if (document.pictureInPictureElement) {
                    await document.exitPictureInPicture();
                    return true;
                }
                const videos = Array.from(document.querySelectorAll('video'))
                    .filter(video => !video.disablePictureInPicture && video.readyState > 0)
                    .sort((a, b) => Number(a.paused) - Number(b.paused) ||
                        b.clientWidth * b.clientHeight - a.clientWidth * a.clientHeight);
                if (!document.pictureInPictureEnabled || !videos.length) return false;
                try {
                    await videos[0].requestPictureInPicture();
                    return true;
                } catch {
                    return false;
                }
            })()
            """;
        var parameters = JsonSerializer.Serialize(new
        {
            expression,
            userGesture = true,
            awaitPromise = true,
            returnByValue = true
        });
        var result = await core!.CallDevToolsProtocolMethodAsync("Runtime.evaluate", parameters);
        using var response = JsonDocument.Parse(result);
        return response.RootElement.TryGetProperty("result", out var evaluation)
            && evaluation.TryGetProperty("value", out var value)
            && value.ValueKind == JsonValueKind.True;
    }

    public async Task<CoreWebView2BrowserExtension> AddExtensionAsync(string folder)
    {
        await InitializeAsync();
        return await core!.Profile.AddBrowserExtensionAsync(Path.GetFullPath(folder));
    }

    public async Task<IReadOnlyList<CoreWebView2BrowserExtension>> GetExtensionsAsync()
    {
        await InitializeAsync();
        return await core!.Profile.GetBrowserExtensionsAsync();
    }

    public async Task ClearBrowsingDataAsync()
    {
        await InitializeAsync();
        await core!.Profile.ClearBrowsingDataAsync();
    }

    public async Task SetDownloadFolderAsync(string folder)
    {
        await InitializeAsync();
        core!.Profile.DefaultDownloadFolderPath = Path.GetFullPath(folder);
    }

    private void NavigationStarting(object? sender, CoreWebView2NavigationStartingEventArgs args)
    {
        var address = WebAddress(args.Uri);
        var fromShell = !args.IsRedirected && shellNavigation is not null && shellNavigation == address;
        if (fromShell)
            shellNavigation = null;

        if (ShouldCancelNavigation?.Invoke(args.Uri) == true)
        {
            args.Cancel = true;
            return;
        }

        var openPeek = OpenPeek;
        if (openPeek is not null && !fromShell && currentDocument is not null && args.IsUserInitiated && !args.IsRedirected
            && args.NavigationKind == CoreWebView2NavigationKind.NewDocument
            && address is not null && ShouldPeekLink?.Invoke(args.Uri) == true)
        {
            args.Cancel = true;
            var peekAddress = args.Uri;
            _ = View.Dispatcher.InvokeAsync(() =>
            {
                if (!disposed)
                    openPeek(peekAddress);
            });
            return;
        }

        hasNavigated = true;
        navigationId = args.NavigationId;
        pendingNavigation = address;
        IsLoading = true;
        LastError = null;
        NotifyChanged();
    }

    private void NavigationCompleted(object? sender, CoreWebView2NavigationCompletedEventArgs args)
    {
        if (navigationId != args.NavigationId)
            return;

        pendingNavigation = null;
        IsLoading = false;
        if (!args.IsSuccess && args.WebErrorStatus != CoreWebView2WebErrorStatus.OperationCanceled)
            LastError = args.HttpStatusCode >= 400 ? $"HTTP {args.HttpStatusCode}" : $"Page load failed ({args.WebErrorStatus}).";

        NotifyChanged();
        NavigationFinished?.Invoke(this, args);
    }

    private void SourceChanged(object? sender, CoreWebView2SourceChangedEventArgs args)
    {
        if (core is null)
            return;

        Url = core.Source;
        currentDocument = WebAddress(Url);
        NotifyChanged();
    }

    private void ConfigureTrackingFilter()
    {
        if (core is null || trackerBlocklist.IsEmpty)
            return;

        if (blockThirdPartyTrackers)
            core.AddWebResourceRequestedFilter(TrackerFilter, CoreWebView2WebResourceContext.All,
                CoreWebView2WebResourceRequestSourceKinds.Document);
        else
            core.RemoveWebResourceRequestedFilter(TrackerFilter, CoreWebView2WebResourceContext.All,
                CoreWebView2WebResourceRequestSourceKinds.Document);
    }

    private void WebResourceRequested(object? sender, CoreWebView2WebResourceRequestedEventArgs args)
    {
        var topLevel = pendingNavigation ?? currentDocument;
        if (core is null || !blockThirdPartyTrackers || topLevel is null || WebAddress(args.Request.Uri) is not { } request)
            return;

        // WebView2 reports top-level documents and frames under the same context. Allow
        // document requests when a top-level navigation is pending, including redirects.
        if (args.ResourceContext == CoreWebView2WebResourceContext.Document && pendingNavigation is not null)
            return;

        if (!trackerBlocklist.ShouldBlock(topLevel, request))
            return;

        var headers = args.Request.Headers;
        if (headers.Contains("Sec-Fetch-Site") && headers.GetHeader("Sec-Fetch-Site") is "same-origin" or "same-site")
            return;

        args.Response = core.Environment.CreateWebResourceResponse(Stream.Null, 403, "Blocked by Cra", "Cache-Control: no-store\r\n");
    }

    private void BrowserChanged(object? sender, object args) => NotifyChanged();

    private void CloseRequested(object? sender, object args) => WindowCloseRequested?.Invoke(this, EventArgs.Empty);

    private void DownloadStarting(object? sender, CoreWebView2DownloadStartingEventArgs args)
    {
        if (DownloadStarted is not null)
            DownloadStarted.Invoke(this, new BrowserDownload(args.DownloadOperation, IsPrivate));
    }

    private void ProcessFailed(object? sender, CoreWebView2ProcessFailedEventArgs args)
    {
        if (args.ProcessFailedKind is CoreWebView2ProcessFailedKind.BrowserProcessExited
            or CoreWebView2ProcessFailedKind.RenderProcessExited)
        {
            IsLoading = false;
            if (args.ProcessFailedKind == CoreWebView2ProcessFailedKind.BrowserProcessExited)
            {
                engineExited = true;
                core = null;
                LastError = "The browser engine closed unexpectedly. Reopen Cra to try again.";
            }
            else
            {
                LastError = "This page closed unexpectedly. Reload to try again.";
            }
            NotifyChanged(readTitle: false);
        }
    }

    private async void NewWindowRequested(object? sender, CoreWebView2NewWindowRequestedEventArgs args)
    {
        args.Handled = true;
        var openPopup = OpenPopupAsync;
        if (!args.IsUserInitiated || openPopup is null || !IsAddress(args.Uri, allowFile: false))
            return;

        using var deferral = args.GetDeferral();
        try
        {
            var target = await openPopup(this, args.Uri);
            if (target is null || disposed || target.disposed || target.hasNavigated || target == this
                || !StringComparer.OrdinalIgnoreCase.Equals(UserDataFolder, target.UserDataFolder)
                || !StringComparer.OrdinalIgnoreCase.Equals(ProfileName, target.ProfileName)
                || IsPrivate != target.IsPrivate)
                return;

            await target.InitializeAsync();
            if (!disposed && !target.disposed && !target.hasNavigated)
                args.NewWindow = target.core;
        }
        catch (Exception exception) when (exception is InvalidOperationException or COMException or WebView2RuntimeNotFoundException)
        {
            if (!disposed)
            {
                LastError = $"Cra could not open this popup. {exception.Message}";
                NotifyChanged();
            }
        }
    }

    private void NotifyChanged(bool readTitle = true)
    {
        if (disposed)
            return;

        if (readTitle && core is not null)
            Title = core.DocumentTitle;

        Changed?.Invoke(this, EventArgs.Empty);
    }

    private static bool IsAddress(string url, bool allowFile)
    {
        if (!Uri.TryCreate(url, UriKind.Absolute, out var uri))
            return false;

        return uri.Scheme is "https" or "http"
            || string.Equals(url, "about:blank", StringComparison.OrdinalIgnoreCase)
            || (allowFile && uri.IsFile && !uri.IsUnc);
    }

    private static Uri? WebAddress(string url) =>
        Uri.TryCreate(url, UriKind.Absolute, out var uri) && uri.Scheme is "https" or "http" ? uri : null;

    public void Dispose()
    {
        if (disposed)
            return;

        disposed = true;
        View.Dispose();
        core = null;
    }
}
