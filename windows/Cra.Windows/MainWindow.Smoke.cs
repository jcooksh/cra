using System.IO;
using System.Text.Json;
using System.Windows;
using Cra.Windows.Browser;
using Cra.Windows.Core;
using Cra.Windows.State;

namespace Cra.Windows;

public partial class MainWindow
{
    internal async Task RunSmokeAsync(string resultFile)
    {
        var checks = new Dictionary<string, object>();
        try
        {
            using var fixture = new BrowserSmoke.BrowserFixture();
            var url = fixture.Url("/");
            await Dispatcher.InvokeAsync(() => { }, System.Windows.Threading.DispatcherPriority.ApplicationIdle);
            var first = await OpenTabAsync(url);
            var page = ActivePage ?? throw new InvalidOperationException("No browser page was created.");
            await WaitForPageAsync(page);
            checks["engine"] = page.EngineVersion!;
            checks["loadedTitle"] = page.Title;
            Require(first.Url == page.Url && IsWeb(first.Url), "Tab URL did not track navigation.");
            SetGroup(first, TabGroup.Pinned);
            Require(first.Home == first.Url, "Pinned tab did not snapshot its home.");

            var second = await OpenTabAsync(url + "#second");
            await WaitForPageAsync(ActivePage!);
            await ToggleSplitAsync();
            Require(first.SplitWith == second.Id && second.SplitWith == first.Id, "Split panes were not paired.");
            Require(views.Values.Count(view => view.View.IsVisible) == 2, "Split panes were not visible.");
            checks["splitView"] = true;
            await ToggleSplitAsync();
            Require(first.SplitWith is null && second.SplitWith is null, "Split did not close.");
            await CloseTabAsync(second);
            Require(State.Archive.Any(entry => entry.Tab.Id == second.Id), "Closed tab was not archived.");
            await RestoreAsync(State.Archive.First());
            Require(Active?.Id == second.Id && State.Archive.Count == 0, "Archive restore failed.");
            checks["archiveRestore"] = true;

            var work = new Space { Name = "Smoke Work" };
            State.Spaces.Add(work);
            await SwitchSpaceAsync(work);
            Require(Active is null, "Tabs leaked into another space.");
            await OpenTabAsync(url + "#work");
            await SwitchSpaceAsync(State.Spaces[0]);
            Require(Active is not null, "Space did not restore its selection.");
            var reopened = new StateStore(dataRoot).State;
            Require(reopened.Spaces.Count >= 2 && reopened.Spaces[0].Tabs.Any(t => t.Id == first.Id && t.Group == TabGroup.Pinned),
                "Pinned tab or space was missing from saved state.");
            checks["spacePersistence"] = true;
            checks["sharedCoreBundled"] = BrowserRules.IsAvailable;
            if (BrowserRules.IsAvailable)
            {
                var search = await BrowserRules.ResolveAddressAsync("smoke query", "duckduckgo");
                Require(search?.StartsWith("https://duckduckgo.com/", StringComparison.Ordinal) == true,
                    "Packaged Swift address resolver failed.");
                checks["sharedCore"] = true;
            }

            checks["browser"] = await BrowserSmoke.RunAsync(dataRoot);
            checks["passed"] = true;
        }
        catch (Exception error)
        {
            checks["passed"] = false;
            checks["failure"] = error.ToString();
        }

        await File.WriteAllTextAsync(resultFile, JsonSerializer.Serialize(checks, new JsonSerializerOptions { WriteIndented = true }));
        Application.Current.Shutdown(checks["passed"] is true ? 0 : 1);
    }

    private static async Task WaitForPageAsync(BrowserPage page)
    {
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(40));
        while (page.IsLoading || page.Url == "about:blank" || page.Title.Length == 0)
        {
            if (page.LastError is { } error) throw new InvalidOperationException(error);
            await Task.Delay(50, timeout.Token);
        }
    }

    private static void Require(bool condition, string failure)
    {
        if (!condition) throw new InvalidOperationException(failure);
    }
}
