using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using Cra.Windows.Core;
using Cra.Windows.State;
using Cra.Windows.Updates;

namespace Cra.Windows;

public partial class MainWindow
{
    private sealed record Suggestion(string Text, Tab Tab);

    private void SetSidebar(bool visible)
    {
        SidebarColumn.Width = new GridLength(visible ? 254 : 0);
        Sidebar.Visibility = visible ? Visibility.Visible : Visibility.Collapsed;
    }

    private void ToggleSidebarClick(object sender, RoutedEventArgs e) => ToggleSidebar();

    private void ToggleSidebar()
    {
        var visible = Sidebar.Visibility != Visibility.Visible;
        SetSidebar(visible);
        if (!IsAuxiliary) { State.SidebarVisible = visible; Save(); }
    }

    private void OpenCommandBar(bool edit = false)
    {
        composing = true;
        editing = edit ? Active : null;
        Address.Text = edit && Active?.Url != "about:blank" ? Active?.Url ?? "" : "";
        Address.Focus();
        Address.SelectAll();
        ShowSuggestions();
    }

    private void NewTabClick(object sender, RoutedEventArgs e) => OpenCommandBar();

    private void AddressChanged(object sender, TextChangedEventArgs e)
    {
        if (composing) ShowSuggestions();
    }

    private void ShowSuggestions()
    {
        var query = Address.Text.Trim();
        var choices = space.Tabs.Where(tab => tab != editing &&
            (tab.Label.Contains(query, StringComparison.OrdinalIgnoreCase)
                || tab.Url.Contains(query, StringComparison.OrdinalIgnoreCase)))
            .OrderByDescending(tab => tab.LastActive)
            .Take(6).Select(tab => new Suggestion("Switch to  " + tab.Label, tab)).ToArray();
        Suggestions.ItemsSource = choices;
        Suggestions.Visibility = choices.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private async void AddressKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Down && Suggestions.Items.Count > 0)
        {
            Suggestions.SelectedIndex = 0;
            (Suggestions.ItemContainerGenerator.ContainerFromIndex(0) as ListBoxItem)?.Focus();
            e.Handled = true;
        }
        else if (e.Key == Key.Enter)
        {
            e.Handled = true;
            await SubmitAddressAsync();
        }
        else if (e.Key == Key.Escape)
        {
            e.Handled = true;
            CloseCommandBar();
        }
    }

    private async void SuggestionClick(object sender, MouseButtonEventArgs e) => await SelectSuggestionAsync();

    private async void SuggestionKeyDown(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Enter)
        {
            e.Handled = true;
            await SelectSuggestionAsync();
        }
        else if (e.Key == Key.Escape)
        {
            e.Handled = true;
            CloseCommandBar();
        }
    }

    private async Task SelectSuggestionAsync()
    {
        if (Suggestions.SelectedItem is Suggestion result)
        {
            CloseCommandBar();
            await SelectTabAsync(result.Tab);
        }
    }

    private void CloseCommandBar()
    {
        composing = false;
        editing = null;
        Suggestions.Visibility = Visibility.Collapsed;
        Address.Text = Active?.Url == "about:blank" ? "" : Active?.Url ?? "";
        if (ActivePage is { } page) page.View.Focus();
        else Toolbar.Focus();
    }

    private async Task SubmitAddressAsync()
    {
        var input = Address.Text.Trim();
        var target = composing ? editing : Active;
        string? url;
        try
        {
            url = BrowserRules.IsAvailable
                ? await BrowserRules.ResolveAddressAsync(input, State.SearchEngine)
                : ResolveAddress(input);
        }
        catch (Exception error)
        {
            Report("Command bar could not resolve this address. " + error.Message);
            return;
        }
        if (url is null || closed) return;

        CloseCommandBar();
        if (target is { Group: not TabGroup.Today })
        {
            try
            {
                if (BrowserRules.IsAvailable
                    ? await BrowserRules.OpensNewTabAsync(url, target.Home)
                    : IsWeb(url) && IsWeb(target.Home) &&
                      !HostMatches(new Uri(url).Host, new Uri(target.Home).Host))
                    target = null;
            }
            catch (Exception error)
            {
                Report("Could not check the pinned tab’s address. " + error.Message);
                return;
            }
        }
        if (target is null) await OpenTabAsync(url);
        else await NavigateTabAsync(target, url);
    }

    // Development builds compiled without the packaged Swift runtime can still browse.
    private string? ResolveAddress(string input)
    {
        if (input.Length == 0) return null;
        if (IsWeb(input) || input == "about:blank") return input;
        if (Uri.TryCreate(input, UriKind.Absolute, out var local) && local.IsFile && !local.IsUnc) return local.AbsoluteUri;
        if (!input.Any(char.IsWhiteSpace) && Uri.TryCreate("https://" + input, UriKind.Absolute, out var uri)
            && (uri.Host.Contains('.') || uri.IsLoopback) && uri.UserInfo.Length == 0)
            return uri.AbsoluteUri;
        var search = State.SearchEngine switch
        {
            "duckduckgo" => "https://duckduckgo.com/?q=",
            "bing" => "https://www.bing.com/search?q=",
            _ => "https://www.google.com/search?q="
        };
        return search + Uri.EscapeDataString(input);
    }

    private async void WindowKeyDown(object sender, KeyEventArgs e)
    {
        var key = e.Key == Key.System ? e.SystemKey : e.Key;
        var modifiers = Keyboard.Modifiers;
        var control = modifiers.HasFlag(ModifierKeys.Control);
        var shift = modifiers.HasFlag(ModifierKeys.Shift);
        var alt = modifiers.HasFlag(ModifierKeys.Alt);
        if (key == Key.Escape && IsAuxiliary && !composing && !e.Handled)
        {
            e.Handled = true;
            Close();
            return;
        }

        if (key == Key.F12 && !control && !shift && !alt)
        {
            e.Handled = true;
            ActivePage?.ShowDevTools();
            return;
        }

        if (!control || e.Handled) return;
        e.Handled = true;
        switch (key, shift, alt)
        {
            case (Key.T, true, false): await RestoreAsync(State.Archive.FirstOrDefault()); break;
            case (Key.T, false, false): OpenCommandBar(); break;
            case (Key.L, false, false): OpenCommandBar(edit: true); break;
            case (Key.S, false, false): ToggleSidebar(); break;
            case (Key.W, false, false): if (Active is { } tab) await CloseTabAsync(tab); break;
            case (Key.D, false, false):
                if (Active is { } current) SetGroup(current, current.Group == TabGroup.Pinned ? TabGroup.Today : TabGroup.Pinned);
                break;
            case (Key.R, false, false): ActivePage?.Reload(); break;
            case (Key.P, false, false): ActivePage?.Print(); break;
            case (Key.F, false, false): if (ActivePage is { } page) await page.ShowFind(); break;
            case (Key.N, true, false): await OpenAuxiliaryAsync(WindowKind.Private); break;
            case (Key.N, false, true): await OpenAuxiliaryAsync(WindowKind.Little); break;
            case (Key.Y, false, false): ShowLibrary("History"); break;
            case (Key.J, false, false): ShowLibrary("Downloads"); break;
            case (Key.K, true, false): await ClearTodayAsync(); break;
            case (Key.C, true, false): CopyAddress(); break;
            case (Key.OemPlus, true, false): await ToggleSplitAsync(); break;
            case (Key.OemComma, false, false): ShowSettings(); break;
            case (Key.Tab, _, false): await SelectRecentAsync(shift); break;
            case (Key.OemPlus, false, false):
            case (Key.Add, false, false): if (ActivePage is { } larger) larger.ZoomFactor += 0.1; break;
            case (Key.OemMinus, false, false):
            case (Key.Subtract, false, false): if (ActivePage is { } smaller) smaller.ZoomFactor -= 0.1; break;
            case (Key.D0, false, false): if (ActivePage is { } original) original.ZoomFactor = 1; break;
            default:
                if (key is >= Key.D1 and <= Key.D9)
                {
                    var index = key - Key.D1;
                    if (alt && index < State.Spaces.Count) await SwitchSpaceAsync(State.Spaces[index]);
                    else if (!alt && index < space.Tabs.Count) await SelectTabAsync(space.Tabs[index]);
                }
                else e.Handled = false;
                break;
        }
    }

    private async Task SelectRecentAsync(bool reverse)
    {
        var otherTabs = space.Tabs.Where(tab => tab.Id != selected).OrderByDescending(tab => tab.LastActive);
        var next = reverse ? otherTabs.LastOrDefault() : otherTabs.FirstOrDefault();
        if (next is not null) await SelectTabAsync(next);
    }

    private async Task ClearTodayAsync()
    {
        foreach (var tab in space.Tabs.Where(t => t.Group == TabGroup.Today).ToArray())
            await CloseTabAsync(tab);
    }

    private void BackClick(object sender, RoutedEventArgs e) => ActivePage?.Back();
    private void ForwardClick(object sender, RoutedEventArgs e) => ActivePage?.Forward();
    private void ReloadClick(object sender, RoutedEventArgs e) { if (ActivePage?.IsLoading == true) ActivePage.Stop(); else ActivePage?.Reload(); }

    private async void SplitClick(object sender, RoutedEventArgs e) => await ToggleSplitAsync();

    private async Task ToggleSplitAsync()
    {
        if (Active is not { } first) return;
        if (first.SplitWith is { } id)
        {
            first.SplitWith = null;
            if (space.Tabs.FirstOrDefault(t => t.Id == id) is { } other) other.SplitWith = null;
            await SelectTabAsync(first);
            return;
        }

        var second = space.Tabs.LastOrDefault(tab => tab != first && tab.SplitWith is null);
        if (second is null)
        {
            second = new Tab();
            space.Tabs.Add(second);
        }
        first.SplitWith = second.Id;
        second.SplitWith = first.Id;
        await SelectTabAsync(first);
    }

    private void AddSpaceClick(object sender, RoutedEventArgs e) => AddSpace();

    private async void AddSpace()
    {
        var title = Ask("New space", "Name");
        if (title is null) return;
        var next = new Space { Name = title };
        State.Spaces.Add(next);
        await SwitchSpaceAsync(next);
    }

    private async void SpaceChanged(object sender, SelectionChangedEventArgs e)
    {
        if (!rendering && Spaces.SelectedItem is Space next) await SwitchSpaceAsync(next);
    }

    private void RenameTab(Tab tab)
    {
        if (Ask("Rename tab", "Name", tab.Label) is { } name) { tab.Name = name; Save(); }
    }

    private void RenameFolder(Folder folder)
    {
        if (Ask("Rename folder", "Name", folder.Name) is { } name) { folder.Name = name; Save(); }
    }

    private void DeleteFolder(Folder folder)
    {
        if (MessageBox.Show(this, "Move the folder’s tabs back to Pinned and remove the folder?", "Delete folder",
                MessageBoxButton.YesNo, MessageBoxImage.Question) != MessageBoxResult.Yes)
            return;
        foreach (var tab in space.Tabs.Where(t => t.Folder == folder.Id)) tab.Folder = null;
        space.Folders.Remove(folder);
        Save();
    }

    private void AddFolder()
    {
        if (Ask("New pinned folder", "Name") is { } name) { space.Folders.Add(new() { Name = name }); Save(); }
    }

    private void CopyAddress()
    {
        if (Active is { } tab && IsWeb(tab.Url))
        {
            Clipboard.SetText(tab.Url);
            Report("Link copied");
        }
    }

    private void AppMenuClick(object sender, RoutedEventArgs e)
    {
        OpenMenu((Button)sender,
            Item("New tab  Ctrl+T", () => OpenCommandBar()),
            Item("New Little Window  Ctrl+Alt+N", async () => await OpenAuxiliaryAsync(WindowKind.Little)),
            Item("New private window  Ctrl+Shift+N", async () => await OpenAuxiliaryAsync(WindowKind.Private)),
            Item("New space…", AddSpace), Item("New pinned folder…", AddFolder),
            Item("Restore closed tab  Ctrl+Shift+T", async () => await RestoreAsync(State.Archive.FirstOrDefault())),
            Item("Clear Today tabs", async () => await ClearTodayAsync()),
            Item("Library", () => ShowLibrary("Archive")), Item("Settings", ShowSettings),
            Item("Check for updates", async () => await WindowsUpdates.CheckAsync()),
            Item("Exit Cra", () => Application.Current.Shutdown()));
    }

    private void PageMenuClick(object sender, RoutedEventArgs e)
    {
        var page = ActivePage;
        var tab = Active;
        OpenMenu((Button)sender,
            Item("Find on page  Ctrl+F", async () => { if (page is not null) await page.ShowFind(); }, page is not null),
            Item("Copy URL", CopyAddress, tab is not null),
            Item("Open local file…", async () => await OpenLocalFileAsync()),
            Item("Pin / unpin", () => { if (tab is not null) SetGroup(tab, tab.Group == TabGroup.Pinned ? TabGroup.Today : TabGroup.Pinned); }, tab is not null),
            Item("Open in Peek", async () => { if (tab is not null) await OpenAuxiliaryAsync(WindowKind.Peek, tab.Url); }, tab is not null),
            Item("Open in Little Window", async () => { if (tab is not null) await OpenAuxiliaryAsync(WindowKind.Little, tab.Url); }, tab is not null),
            Item(page?.IsMuted == true ? "Unmute tab" : "Mute tab", () => { if (page is not null) page.IsMuted = !page.IsMuted; }, page is not null),
            Item("Print…", () => page?.Print(), page is not null),
            Item("Capture page…", async () => await CapturePageAsync(page), page is not null),
            Item("Picture in Picture", async () => await EnablePictureInPictureAsync(page), page is not null),
            Item("Developer Tools  F12", () => page?.ShowDevTools(), page is not null),
            Item(State.DeveloperMode ? "Disable Developer Mode" : "Enable Developer Mode", () =>
            {
                State.DeveloperMode = !State.DeveloperMode; Save();
            }),
            Item("Install unpacked extension…", async () => await InstallExtensionAsync(page), page is not null && !IsPrivate),
            Item("Manage extensions…", async () => await ManageExtensionsAsync(page), page is not null && !IsPrivate),
            Item("Downloads", () => ShowLibrary("Downloads")));
    }

    private async Task RestoreAsync(ArchiveEntry? record)
    {
        if (record is null || !State.Archive.Remove(record)) return;
        var original = State.Spaces.FirstOrDefault(s => s.Id == record.Space) ?? space;
        var tab = record.Tab;
        if (tab.Folder is { } folder && !original.Folders.Any(f => f.Id == folder)) tab.Folder = null;
        tab.SplitWith = null;
        original.Tabs.Add(tab);
        await SwitchSpaceAsync(original);
        await SelectTabAsync(tab);
    }
}
