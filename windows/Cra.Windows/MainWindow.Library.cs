using System.Globalization;
using System.IO;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using Cra.Windows.Browser;
using Cra.Windows.Core;
using Cra.Windows.State;
using Cra.Windows.Updates;

using Microsoft.Win32;

namespace Cra.Windows;

public partial class MainWindow
{
    private void LibraryClick(object sender, RoutedEventArgs e) => ShowLibrary("Archive");
    private void SettingsClick(object sender, RoutedEventArgs e) => ShowSettings();

    private Window ToolWindow(string title, double width, double height, UIElement content) => new()
    {
        Title = title, Owner = this, Width = width, Height = height, MinWidth = 320, MinHeight = 200,
        Background = (Brush)new BrushConverter().ConvertFromString("#292036")!,
        Content = content, WindowStartupLocation = WindowStartupLocation.CenterOwner
    };

    private string? Ask(string title, string label, string value = "", bool multiline = false)
    {
        var panel = new DockPanel { Margin = new Thickness(15) };
        var text = new TextBlock { Text = label, Margin = new Thickness(0, 0, 0, 8), TextWrapping = TextWrapping.Wrap };
        DockPanel.SetDock(text, Dock.Top);
        panel.Children.Add(text);
        var actions = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 10, 0, 0) };
        var ok = new Button { Content = "Save", IsDefault = true, MinWidth = 70, Margin = new Thickness(0, 0, 6, 0) };
        actions.Children.Add(ok);
        actions.Children.Add(new Button { Content = "Cancel", IsCancel = true, MinWidth = 70 });
        DockPanel.SetDock(actions, Dock.Bottom);
        panel.Children.Add(actions);
        var input = new TextBox
        {
            Text = value, TextWrapping = TextWrapping.Wrap, AcceptsReturn = multiline,
            VerticalContentAlignment = multiline ? VerticalAlignment.Top : VerticalAlignment.Center,
            VerticalScrollBarVisibility = multiline ? ScrollBarVisibility.Auto : ScrollBarVisibility.Disabled
        };
        System.Windows.Automation.AutomationProperties.SetName(input, label);
        panel.Children.Add(input);
        var dialog = ToolWindow(title, multiline ? 655 : 415, multiline ? 430 : 175, panel);
        dialog.ResizeMode = multiline ? ResizeMode.CanResize : ResizeMode.NoResize;
        dialog.MinHeight = multiline ? 240 : 160;
        dialog.ShowInTaskbar = false;
        ok.Click += (_, _) => dialog.DialogResult = true;
        dialog.Loaded += (_, _) => { input.Focus(); input.SelectAll(); };
        return dialog.ShowDialog() == true && !string.IsNullOrWhiteSpace(input.Text) ? input.Text.Trim() : null;
    }

    private static StackPanel SectionPanel() => new() { Margin = new Thickness(15) };

    private static Button SectionButton(string title, Action action)
    {
        var button = new Button
        {
            Content = new TextBlock { Text = title, TextWrapping = TextWrapping.Wrap },
            HorizontalContentAlignment = HorizontalAlignment.Left, Margin = new Thickness(0, 0, 0, 5)
        };
        button.Click += (_, _) => action();
        return button;
    }

    private static void Heading(StackPanel panel, string title)
    {
        panel.Children.Add(new TextBlock
        {
            Text = title, FontWeight = FontWeights.SemiBold, FontSize = 15,
            Margin = new Thickness(0, 7, 0, 8)
        });
    }

    private void ShowLibrary(string initial)
    {
        if (IsPrivate && initial != "Downloads") return;
        var sections = new TabControl { Margin = new Thickness(10) };
        var dialog = ToolWindow("Cra Library", 720, 565, sections);
        var labels = IsPrivate ? new[] { "Downloads" } : new[] { "Archive", "History", "Downloads", "Spaces", "Boosts", "Easels" };
        foreach (var label in labels)
        {
            var panel = SectionPanel();
            var scroll = new ScrollViewer { Content = panel, Background = new SolidColorBrush(Color.FromRgb(41, 32, 54)) };
            sections.Items.Add(new TabItem { Header = label, Content = scroll });
            void Refresh()
            {
                panel.Children.Clear();
                FillLibrarySection(label, panel, dialog);
            }
            Refresh();
            if (label == "Downloads")
            {
                var timer = new System.Windows.Threading.DispatcherTimer(TimeSpan.FromSeconds(1),
                    System.Windows.Threading.DispatcherPriority.Background, (_, _) => Refresh(), Dispatcher);
                dialog.Closed += (_, _) => timer.Stop();
            }
        }
        sections.SelectedIndex = Math.Max(0, Array.IndexOf(labels, initial));
        dialog.Show();
    }

    private void FillLibrarySection(string label, StackPanel panel, Window dialog)
    {
        switch (label)
        {
            case "Archive":
                if (State.Archive.Count == 0) Heading(panel, "No archived tabs");
                foreach (var entry in State.Archive.Take(100))
                    panel.Children.Add(SectionButton(entry.Tab.Label, async () => { dialog.Close(); await RestoreAsync(entry); }));
                break;
            case "History":
                var history = State.History.Where(h => h.Profile == space.Profile).Reverse().Take(100).ToArray();
                if (history.Length == 0) Heading(panel, "No history for this profile");
                foreach (var visit in history)
                    panel.Children.Add(SectionButton($"{visit.Title}   ·   {new Uri(visit.Url).Host}",
                        async () => { dialog.Close(); await OpenTabAsync(visit.Url); }));
                break;
            case "Downloads":
                if (downloads.Count == 0) Heading(panel, "No downloads in this window");
                foreach (var download in downloads.AsEnumerable().Reverse())
                {
                    var row = new DockPanel { Margin = new Thickness(0, 0, 0, 8) };
                    if (download.State == Microsoft.Web.WebView2.Core.CoreWebView2DownloadState.InProgress)
                    {
                        var cancel = SectionButton("Cancel", download.Cancel);
                        DockPanel.SetDock(cancel, Dock.Right);
                        row.Children.Add(cancel);
                    }
                    row.Children.Add(new TextBlock
                    {
                        Text = $"{Path.GetFileName(download.Path)}   ·   {download.State}   ·   {download.BytesReceived:N0} bytes",
                        TextWrapping = TextWrapping.Wrap
                    });
                    panel.Children.Add(row);
                }
                panel.Children.Add(SectionButton("Open engine downloads", () => ActivePage?.ShowDownloads()));
                break;
            case "Spaces":
                foreach (var item in State.Spaces)
                    panel.Children.Add(SectionButton(item.Name, async () => { dialog.Close(); await SwitchSpaceAsync(item); }));
                panel.Children.Add(SectionButton("New space…", () => { dialog.Close(); AddSpace(); }));
                break;
            case "Boosts":
                panel.Children.Add(SectionButton("New site CSS boost…", () => { dialog.Close(); EditBoost(null); }));
                foreach (var boost in State.Boosts)
                {
                    var button = SectionButton(boost.Host, () => { dialog.Close(); EditBoost(boost); });
                    MenuAt(button, Item("Remove boost", () => { State.Boosts.Remove(boost); Save(); dialog.Close(); ActivePage?.Reload(); }));
                    panel.Children.Add(button);
                }
                break;
            case "Easels":
                panel.Children.Add(SectionButton("New easel…", () => { dialog.Close(); EditEasel(null); }));
                foreach (var easel in State.Easels)
                {
                    var button = SectionButton(easel.Name, () => { dialog.Close(); EditEasel(easel); });
                    MenuAt(button, Item("Delete easel", () =>
                    {
                        if (MessageBox.Show(dialog, "Delete this easel?", "Delete easel", MessageBoxButton.YesNo) != MessageBoxResult.Yes) return;
                        State.Easels.Remove(easel);
                        Save();
                        dialog.Close();
                    }));
                    panel.Children.Add(button);
                }
                break;
        }
    }

    private void ShowSettings()
    {
        if (IsPrivate) return;
        var panel = SectionPanel();
        var dialog = ToolWindow("Cra Settings", 610, 545, new ScrollViewer { Content = panel });
        Heading(panel, "Current space");
        panel.Children.Add(SectionButton("Name: " + space.Name, () =>
        {
            if (Ask("Rename space", "Name", space.Name) is { } name) { space.Name = name; Save(); dialog.Close(); }
        }));
        panel.Children.Add(SectionButton("Sidebar color: " + space.Color, () =>
        {
            if (Ask("Space color", "Hex color (#RRGGBB)", space.Color) is { Length: 7 } color
                && color.StartsWith('#') && int.TryParse(color[1..], NumberStyles.HexNumber, null, out _))
            {
                space.Color = color;
                Save();
                dialog.Close();
            }
        }));
        var profileMenu = new ComboBox { DisplayMemberPath = "Name", MinHeight = 30, Margin = new Thickness(0, 0, 0, 5) };
        profileMenu.ItemsSource = State.Profiles;
        profileMenu.SelectedItem = State.Profiles.FirstOrDefault(p => p.Key == space.Profile);
        profileMenu.SelectionChanged += async (_, _) =>
        {
            if (profileMenu.SelectedItem is not Profile selectedProfile || space.Profile == selectedProfile.Key) return;
            await ChangeProfileAsync(selectedProfile);
            dialog.Close();
        };
        panel.Children.Add(profileMenu);
        panel.Children.Add(SectionButton("Create and use a new profile…", async () =>
        {
            if (Ask("New profile", "Profile name") is not { } name) return;
            var profile = new Profile("Cra-" + Guid.NewGuid().ToString("N"), name);
            State.Profiles.Add(profile);
            await ChangeProfileAsync(profile);
            dialog.Close();
        }));
        Heading(panel, "Browsing");
        panel.Children.Add(SectionButton("Choose Cra as default browser…", () =>
        {
            try { DefaultBrowser.ShowSettings(); }
            catch (Exception error) { Report("Could not open default browser settings. " + error.Message); }
        }));
        panel.Children.Add(SectionButton("Search engine: " + State.SearchEngine, () =>
        {
            var name = Ask("Search engine", "Google, Bing, DuckDuckGo", State.SearchEngine)?.ToLowerInvariant();
            if (name is "google" or "bing" or "duckduckgo") { State.SearchEngine = name; Save(); dialog.Close(); }
        }));
        panel.Children.Add(SectionButton("Auto-archive Today after " + State.AutoArchiveHours + " hours", () =>
        {
            if (int.TryParse(Ask("Auto-archive", "Hours (0 disables auto-archive)", State.AutoArchiveHours.ToString()), out var hours)
                && hours is >= 0 and <= 4320) { State.AutoArchiveHours = hours; Save(); AutoArchive(); dialog.Close(); }
        }));
        var blockers = new CheckBox
        {
            Content = "Block third-party ads and trackers",
            Foreground = Brushes.White,
            IsChecked = State.BlockTrackers,
            Margin = new Thickness(0, 6, 0, 8)
        };
        blockers.Click += (_, _) =>
        {
            State.BlockTrackers = blockers.IsChecked == true;
            foreach (var page in views.Values) page.BlockThirdPartyTrackers = State.BlockTrackers;
            Save();
        };
        panel.Children.Add(blockers);
        panel.Children.Add(SectionButton("Air Traffic Control…", () => { dialog.Close(); EditRoute(); }));
        if (BrowserRules.IsAvailable)
            panel.Children.Add(SectionButton("Import Arc sidebar…", async () => { dialog.Close(); await ImportArcAsync(); }));
        panel.Children.Add(SectionButton("Import bookmarks from HTML…", () => { dialog.Close(); ImportBookmarks(); }));
        panel.Children.Add(SectionButton("Clear browsing data for this profile…", async () =>
        {
            if (MessageBox.Show(dialog, "Clear cookies, site storage, and browsing history for this profile?", "Clear browsing data",
                    MessageBoxButton.YesNo, MessageBoxImage.Question) != MessageBoxResult.Yes)
                return;
            if (ActivePage is not { } page)
            {
                MessageBox.Show(dialog, "Open a tab using this profile first.", "Clear browsing data");
                return;
            }
            try
            {
                await page.ClearBrowsingDataAsync();
                State.History.RemoveAll(h => h.Profile == space.Profile);
                Save();
            }
            catch (Exception error) { Report(error.Message); }
        }));
        Heading(panel, "Updates");
        panel.Children.Add(SectionButton("Check for updates", async () => { dialog.Close(); await WindowsUpdates.CheckAsync(); }));
        panel.Children.Add(new TextBlock { Text = $"Cra {typeof(App).Assembly.GetName().Version?.ToString(3)} · Chromium {ActivePage?.EngineVersion ?? "not loaded"}" });
        dialog.ShowDialog();
    }

    private async Task ChangeProfileAsync(Profile profile)
    {
        foreach (var tab in space.Tabs)
        {
            if (!views.Remove(tab.Id, out var view)) continue;
            Pages.Children.Remove(view.View);
            view.Dispose();
        }
        space.Profile = profile.Key;
        Save();
        if (Active is { } tabToLoad) await SelectTabAsync(tabToLoad);
    }

    private void EditRoute()
    {
        var host = Ask("Air Traffic Control", "Domain to open in " + space.Name);
        if (host is null || !Uri.TryCreate("https://" + host, UriKind.Absolute, out var url)
            || url.Host.Length == 0 || url.PathAndQuery != "/" || url.UserInfo.Length != 0 || !url.IsDefaultPort)
            return;
        State.LinkRules.RemoveAll(r => r.Host.Equals(url.IdnHost, StringComparison.OrdinalIgnoreCase));
        State.LinkRules.Add(new(url.IdnHost, space.Id));
        Save();
    }

    private async void EditBoost(Boost? existing)
    {
        var currentHost = Active is { } tab && IsWeb(tab.Url) ? new Uri(tab.Url).IdnHost : "";
        var host = existing?.Host ?? Ask("New boost", "Site domain", currentHost);
        if (host is null || Uri.CheckHostName(host) == UriHostNameType.Unknown) return;
        if (Ask("CSS boost", $"Styles for {host}", existing?.Css ?? "", multiline: true) is not { } css) return;
        State.Boosts.RemoveAll(boost => boost.Host.Equals(host, StringComparison.OrdinalIgnoreCase));
        State.Boosts.Add(new(host, css));
        Save();
        if (ActivePage is { } page) await ApplyBoostAsync(page);
    }

    private async Task ApplyBoostAsync(BrowserPage page)
    {
        if (!IsWeb(page.Url)) return;
        var host = new Uri(page.Url).IdnHost;
        var css = string.Join("\n", State.Boosts.Where(b => HostMatches(host, b.Host)).Select(b => b.Css));
        if (css.Length == 0) return;
        // Serialize the tuple so user CSS remains data, and recheck origin after the async call.
        var values = JsonSerializer.Serialize(new[] { new Uri(page.Url).GetLeftPart(UriPartial.Authority), css });
        try
        {
            await page.ExecuteScriptAsync("(([origin, css]) => { if (location.origin !== origin) return; " +
                "let style = document.getElementById('cra-user-boost'); if (!style) { style = document.createElement('style'); " +
                "style.id = 'cra-user-boost'; document.head.appendChild(style); } style.textContent = css; })(" + values + ")");
        }
        catch (Exception error) { if (!closed) Report("Boost could not be applied. " + error.Message); }
    }

    private void EditEasel(Easel? existing)
    {
        var title = existing?.Name ?? Ask("New easel", "Name");
        if (title is null) return;
        if (Ask(title, "Easel notes and links", existing?.Content ?? "", multiline: true) is not { } content) return;
        if (existing is not null) State.Easels.Remove(existing);
        State.Easels.Add(new(existing?.Id ?? Guid.NewGuid(), title, content));
        Save();
    }

    private async Task OpenLocalFileAsync()
    {
        var picker = new OpenFileDialog { Title = "Open a local file", Filter = "All files (*.*)|*.*" };
        if (picker.ShowDialog(this) == true)
            await OpenTabAsync(new Uri(picker.FileName).AbsoluteUri);
    }

    private async Task CapturePageAsync(BrowserPage? page)
    {
        if (page is null) return;
        var picker = new SaveFileDialog { Filter = "PNG image (*.png)|*.png", FileName = "Cra capture.png" };
        if (picker.ShowDialog(this) != true) return;
        try
        {
            var png = await page.CaptureAsync();
            await File.WriteAllBytesAsync(picker.FileName, png);
            Report("Capture saved");
        }
        catch (Exception error) { Report("Could not save capture. " + error.Message); }
    }

    private async Task EnablePictureInPictureAsync(BrowserPage? page)
    {
        try
        {
            if (page is not null && !await page.TogglePictureInPictureAsync())
                Report("Picture in Picture is unavailable for this page. Try the video player’s controls.");
        }
        catch (Exception error) { Report(error.Message); }
    }

    private async Task InstallExtensionAsync(BrowserPage? page)
    {
        if (page is null || IsPrivate) return;
        var picker = new OpenFolderDialog { Title = "Choose a trusted unpacked extension" };
        if (picker.ShowDialog(this) != true) return;
        if (MessageBox.Show(this, "Extensions can read or change sites you visit. Install this unpacked extension?",
                "Install extension", MessageBoxButton.YesNo, MessageBoxImage.Warning) != MessageBoxResult.Yes) return;
        try
        {
            var extension = await page.AddExtensionAsync(picker.FolderName);
            Report("Installed " + extension.Name);
        }
        catch (Exception error) { Report("Could not install extension. " + error.Message); }
    }

    private async Task ManageExtensionsAsync(BrowserPage? page)
    {
        if (page is null || IsPrivate) return;
        try
        {
            var panel = SectionPanel();
            var dialog = ToolWindow("Extensions", 520, 370, new ScrollViewer { Content = panel });
            var extensions = await page.GetExtensionsAsync();
            if (extensions.Count == 0) Heading(panel, "No extensions");
            foreach (var extension in extensions)
            {
                var toggle = new CheckBox { Content = extension.Name, Foreground = Brushes.White, IsChecked = extension.IsEnabled };
                toggle.Click += async (_, _) =>
                {
                    try { await extension.EnableAsync(toggle.IsChecked == true); }
                    catch (Exception error) { Report(error.Message); }
                };
                panel.Children.Add(toggle);
                panel.Children.Add(SectionButton("Remove " + extension.Name, async () =>
                {
                    try { await extension.RemoveAsync(); dialog.Close(); }
                    catch (Exception error) { Report(error.Message); }
                }));
            }
            dialog.Show();
        }
        catch (Exception error) { Report(error.Message); }
    }
}
