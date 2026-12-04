using System.IO;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using Cra.Windows.Browser;
using Cra.Windows.Core;
using Cra.Windows.State;
using Cra.Windows.Updates;

namespace Cra.Windows;

public partial class MainWindow : Window
{
    private readonly StateStore store;
    private readonly string dataRoot;
    private readonly WindowKind kind;
    private readonly Dictionary<Guid, BrowserPage> views = [];
    private readonly List<BrowserDownload> downloads = [];
    private readonly GridSplitter splitDivider = new()
    {
        Width = 5, HorizontalAlignment = HorizontalAlignment.Stretch, VerticalAlignment = VerticalAlignment.Stretch,
        Background = new SolidColorBrush(Color.FromRgb(47, 37, 61)), ResizeBehavior = GridResizeBehavior.PreviousAndNext
    };
    private readonly DispatcherTimer archiveTimer = new() { Interval = TimeSpan.FromMinutes(2) };
    private readonly string? fixedProfile;
    private readonly bool privateContext;
    private Space space;
    private Guid? selected;
    private bool rendering;
    private bool composing;
    private bool closed;
    private Tab? editing;
    private BrowserState State => store.State;
    private Tab? Active => space.Tabs.FirstOrDefault(t => t.Id == selected);
    private BrowserPage? ActivePage => selected is { } id ? views.GetValueOrDefault(id) : null;
    private bool IsPrivate => kind == WindowKind.Private || privateContext;
    private bool IsAuxiliary => kind is WindowKind.Peek or WindowKind.Little;

    internal MainWindow(StateStore store, string dataRoot, WindowKind kind, string? profile = null, bool privateContext = false)
    {
        this.store = store;
        this.dataRoot = dataRoot;
        this.kind = kind;
        fixedProfile = profile;
        this.privateContext = privateContext;
        space = State.Spaces.FirstOrDefault(s => s.Id == State.CurrentSpace) ?? State.Spaces[0];
        InitializeComponent();
        Grid.SetColumn(splitDivider, 1);
        splitDivider.Visibility = Visibility.Collapsed;
        Pages.Children.Add(splitDivider);
        if (IsAuxiliary)
        {
            Width = 840;
            Height = 650;
            Title = kind == WindowKind.Peek ? "Cra — Peek" : "Cra — Little Window";
        }
        if (IsPrivate) Title = "Cra — Private";
        store.Changed += RenderSidebar;
        archiveTimer.Tick += (_, _) => AutoArchive();
    }

    private async void WindowLoaded(object sender, RoutedEventArgs e)
    {
        SetSidebar(State.SidebarVisible && !IsAuxiliary);
        RenderSidebar();
        if (kind == WindowKind.Main)
        {
            AutoArchive();
            archiveTimer.Start();
        }
        var restored = space.Tabs.FirstOrDefault(t => t.Id == space.Selected) ?? space.Tabs.LastOrDefault();
        if (restored is not null && selected is null)
            await SelectTabAsync(restored);
        RenderToolbar();
    }

    private void WindowClosed(object? sender, EventArgs e)
    {
        closed = true;
        archiveTimer.Stop();
        store.Changed -= RenderSidebar;
        foreach (var page in views.Values) page.Dispose();
        views.Clear();
    }

    internal void ReportUpdate(string message)
    {
        if (!closed) _ = Dispatcher.InvokeAsync(() => Report(message));
    }

    private void Report(string message)
    {
        SidebarStatus.Text = message;
        SidebarStatus.Visibility = string.IsNullOrEmpty(message) ? Visibility.Collapsed : Visibility.Visible;
    }

    private void Save()
    {
        try { store.Save(); }
        catch (IOException error) { Report("Could not save browser data. " + error.Message); }
        catch (UnauthorizedAccessException error) { Report("Could not save browser data. " + error.Message); }
    }

    private async Task SelectTabAsync(Tab tab, bool navigate = true)
    {
        selected = tab.Id;
        space.Selected = tab.Id;
        tab.LastActive = DateTimeOffset.UtcNow;
        composing = false;
        Suggestions.Visibility = Visibility.Collapsed;
        var page = GetPage(tab);
        var pair = space.Tabs.FirstOrDefault(t => t.Id == tab.SplitWith);
        var partner = pair is null ? null : GetPage(pair);
        ArrangePages(page, partner);
        RenderToolbar();
        Save();
        try
        {
            if (navigate)
            {
                await page.InitializeAsync();
                if (!closed && page.Url == "about:blank" && tab.Url != "about:blank")
                    await page.NavigateAsync(tab.Url);
            }
            if (partner is not null)
            {
                await partner.InitializeAsync();
                if (!closed && partner.Url == "about:blank" && pair!.Url != "about:blank")
                    await partner.NavigateAsync(pair.Url);
            }
        }
        catch (Exception error) { if (!closed) Report("Could not open page. " + error.Message); }
    }

    private void ArrangePages(BrowserPage? active, BrowserPage? partner)
    {
        foreach (var view in views.Values) view.View.Visibility = Visibility.Collapsed;
        if (partner is null)
        {
            if (Pages.ColumnDefinitions.Count != 1)
            {
                Pages.ColumnDefinitions.Clear();
                Pages.ColumnDefinitions.Add(new());
            }
            splitDivider.Visibility = Visibility.Collapsed;
        }
        else if (Pages.ColumnDefinitions.Count != 3)
        {
            Pages.ColumnDefinitions.Clear();
            Pages.ColumnDefinitions.Add(new());
            Pages.ColumnDefinitions.Add(new() { Width = new GridLength(5) });
            Pages.ColumnDefinitions.Add(new());
            splitDivider.Visibility = Visibility.Visible;
        }

        var activeOnRight = partner is not null && space.Tabs.FindIndex(t => t.Id == selected)
            > space.Tabs.FindIndex(t => t.Id == Active?.SplitWith);
        if (active is not null)
        {
            Grid.SetColumn(active.View, activeOnRight ? 2 : 0);
            active.View.Visibility = Visibility.Visible;
        }
        if (partner is not null)
        {
            Grid.SetColumn(partner.View, activeOnRight ? 0 : 2);
            partner.View.Visibility = Visibility.Visible;
        }
        EmptyPage.Visibility = active is null ? Visibility.Visible : Visibility.Collapsed;
    }

    private BrowserPage GetPage(Tab tab)
    {
        if (views.TryGetValue(tab.Id, out var existing)) return existing;
        var profile = fixedProfile ?? space.Profile;
        var page = new BrowserPage(Path.Combine(dataRoot, "WebView2"), profile, IsPrivate)
        {
            BlockThirdPartyTrackers = State.BlockTrackers
        };
        page.ShouldPeekLink = address => !IsAuxiliary && space.Tabs.Contains(tab)
            && tab.Group != TabGroup.Today && IsWeb(page.Url) && IsWeb(address)
            && address != tab.Url && !new Uri(page.Url).IdnHost.Equals(new Uri(address).IdnHost, StringComparison.OrdinalIgnoreCase);
        page.OpenPeek = async address =>
        {
            if (closed || !space.Tabs.Contains(tab)) return;
            try
            {
                if (BrowserRules.IsAvailable && !await BrowserRules.LinkLeavesHostAsync(address, page.Url))
                    await NavigateTabAsync(tab, address);
                else
                    await OpenAuxiliaryAsync(WindowKind.Peek, address);
            }
            catch (Exception error) { if (!closed) Report("Could not open Peek. " + error.Message); }
        };
        views.Add(tab.Id, page);
        Pages.Children.Add(page.View);
        page.Changed += (_, _) =>
        {
            if (closed) return;
            if (tab.Id == selected) RenderToolbar();
            if (page.Url != "about:blank" && (page.Url != tab.Url || page.Title != tab.Title))
            {
                tab.Url = page.Url;
                tab.Title = page.Title;
                Save();
            }
        };
        page.NavigationFinished += async (_, args) =>
        {
            if (closed || !args.IsSuccess || !IsWeb(page.Url)) return;
            if (tab.Group == TabGroup.Today && tab.Home == "about:blank") tab.Home = page.Url;
            if (!IsPrivate)
            {
                var previous = State.History.LastOrDefault();
                if (previous?.Url != page.Url || previous.Profile != profile)
                {
                    State.History.Add(new(page.Url, page.Title, profile, DateTimeOffset.UtcNow));
                    if (State.History.Count > 2000) State.History.RemoveAt(0);
                    Save();
                }
                await ApplyBoostAsync(page);
            }
        };
        page.OpenPopupAsync = async (source, url) =>
        {
            if (closed || source.ProfileName != (fixedProfile ?? space.Profile)) return null;
            var popup = new Tab();
            space.Tabs.Add(popup);
            await SelectTabAsync(popup, navigate: false);
            return views.GetValueOrDefault(popup.Id);
        };
        page.WindowCloseRequested += async (_, _) =>
        {
            if (space.Tabs.Contains(tab)) await CloseTabAsync(tab);
        };
        page.DownloadStarted += (_, item) =>
        {
            downloads.Add(item);
            if (!IsPrivate) Report("Download started");
        };
        return page;
    }

    private void RenderToolbar()
    {
        var page = ActivePage;
        if (!composing && !Address.IsKeyboardFocusWithin)
            Address.Text = Active?.Url is { } url && url != "about:blank" ? url : "";
        BackButton.IsEnabled = page?.CanGoBack == true;
        ForwardButton.IsEnabled = page?.CanGoForward == true;
        ReloadButton.IsEnabled = page is not null;
        ReloadButton.Content = page?.IsLoading == true ? "×" : "⟳";
        if (page?.LastError is { } error) Report(error.ToString() ?? "Navigation failed");
        if (kind == WindowKind.Main)
            Title = Active is { } tab ? tab.Label + " — Cra" : "Cra";
    }

    private void RenderSidebar()
    {
        if (closed || rendering) return;
        rendering = true;
        try
        {
            if (Spaces.Items.Count != State.Spaces.Count || !State.Spaces.SequenceEqual(Spaces.Items.Cast<Space>()))
            {
                Spaces.ItemsSource = State.Spaces.ToArray();
            }
            else
            {
                Spaces.Items.Refresh();
            }
            Spaces.SelectedItem = space;
            Sidebar.Background = (Brush)new BrushConverter().ConvertFromString(space.Color)!;
            TabRows.Children.Clear();
            AddGroup("Favorites", TabGroup.Favorite);
            AddGroup("Pinned", TabGroup.Pinned);
            AddGroup("Today", TabGroup.Today);
        }
        finally { rendering = false; }
    }

    private void AddGroup(string name, TabGroup group)
    {
        var tabs = space.Tabs.Where(tab => tab.Group == group).ToArray();
        if (tabs.Length == 0 && (group != TabGroup.Pinned || space.Folders.Count == 0) && group != TabGroup.Today)
            return;
        TabRows.Children.Add(new TextBlock
        {
            Text = name, FontWeight = FontWeights.SemiBold, Foreground = (Brush)FindResource("Muted"),
            Margin = new Thickness(7, 8, 0, 4)
        });
        if (group == TabGroup.Pinned)
        {
            foreach (var folder in space.Folders)
            {
                var button = RowButton((folder.Expanded ? "▾  " : "▸  ") + folder.Name, folder.Name);
                button.Click += (_, _) => { folder.Expanded = !folder.Expanded; Save(); };
                MenuAt(button, Item("Rename folder…", () => RenameFolder(folder)), Item("Delete folder", () => DeleteFolder(folder)));
                TabRows.Children.Add(button);
                if (folder.Expanded)
                    foreach (var tab in tabs.Where(t => t.Folder == folder.Id)) AddTabRow(tab, 14);
            }
        }
        foreach (var tab in tabs.Where(t => t.Folder is null)) AddTabRow(tab);
    }

    private static Button RowButton(string content, string label) => new()
    {
        Content = new TextBlock { Text = content, TextTrimming = TextTrimming.CharacterEllipsis },
        HorizontalContentAlignment = HorizontalAlignment.Left, Background = Brushes.Transparent,
        BorderBrush = Brushes.Transparent, ToolTip = label, Margin = new Thickness(0, 1, 0, 1)
    };

    private void AddTabRow(Tab tab, double indent = 0)
    {
        var icon = tab.Group switch { TabGroup.Pinned => "◆", TabGroup.Favorite => "★", _ => "·" };
        var label = icon + "  " + tab.Label + (tab.SplitWith is null ? "" : "  ◫");
        if (State.DeveloperMode && Uri.TryCreate(tab.Url, UriKind.Absolute, out var uri) && uri.Host.Length > 0)
            label += "  ·  " + uri.Authority;
        var button = RowButton(label, tab.Label);
        AutomationProperties.SetName(button, tab.Label);
        button.Margin = new Thickness(indent, 1, 0, 1);
        if (selected == tab.Id)
        {
            button.Background = new SolidColorBrush(Color.FromRgb(81, 64, 106));
            button.FontWeight = FontWeights.SemiBold;
        }
        button.Click += async (_, _) => await SelectTabAsync(tab);
        button.PreviewMouseDown += async (_, e) =>
        {
            if (e.ChangedButton != MouseButton.Middle) return;
            e.Handled = true;
            await CloseTabAsync(tab);
        };
        button.ContextMenu = TabMenu(tab);
        TabRows.Children.Add(button);
    }

    private ContextMenu TabMenu(Tab tab)
    {
        var placement = Item("Move to space");
        foreach (var other in State.Spaces.Where(s => s != space))
            placement.Items.Add(Item(other.Name, async () => await MoveTabAsync(tab, other)));

        var folders = Item("Move to folder");
        foreach (var folder in space.Folders)
        {
            folders.Items.Add(Item(folder.Name, () =>
            {
                SetGroup(tab, TabGroup.Pinned);
                tab.Folder = folder.Id;
                Save();
            }));
        }

        return BuildMenu(
            Item(tab.Group == TabGroup.Pinned ? "Unpin tab" : "Pin tab", () => SetGroup(tab, tab.Group == TabGroup.Pinned ? TabGroup.Today : TabGroup.Pinned)),
            Item(tab.Group == TabGroup.Favorite ? "Remove from favorites" : "Add to favorites", () => SetGroup(tab, tab.Group == TabGroup.Favorite ? TabGroup.Today : TabGroup.Favorite)),
            Item("Rename…", () => RenameTab(tab)), Item("Back to pinned URL", async () => await NavigateTabAsync(tab, tab.Home), tab.Group != TabGroup.Today),
            Item("Replace pinned URL with current", () => { tab.Home = tab.Url; Save(); }, tab.Group != TabGroup.Today),
            folders, placement, Item("Open in Peek", async () => await OpenAuxiliaryAsync(WindowKind.Peek, tab.Url)),
            Item("Close", async () => await CloseTabAsync(tab)));
    }

    private static MenuItem Item(string text, Action? action = null, bool enabled = true)
    {
        var item = new MenuItem { Header = text, IsEnabled = enabled };
        if (action is not null) item.Click += (_, _) => action();
        return item;
    }

    private static ContextMenu BuildMenu(params MenuItem[] items)
    {
        var menu = new ContextMenu();
        foreach (var item in items) menu.Items.Add(item);
        return menu;
    }

    private static void MenuAt(FrameworkElement target, params MenuItem[] items)
    {
        target.ContextMenu = BuildMenu(items);
    }

    private static void OpenMenu(FrameworkElement target, params MenuItem[] items)
    {
        MenuAt(target, items);
        target.ContextMenu!.PlacementTarget = target;
        target.ContextMenu.Placement = PlacementMode.Bottom;
        target.ContextMenu.IsOpen = true;
    }

    private void SetGroup(Tab tab, TabGroup group)
    {
        if (tab.Group == TabGroup.Today && group != TabGroup.Today) tab.Home = tab.Url;
        tab.Group = group;
        tab.Folder = null;
        Save();
    }

    private async Task MoveTabAsync(Tab tab, Space target)
    {
        var wasActive = selected == tab.Id;
        RemoveLiveTab(tab);
        tab.Folder = null;
        target.Tabs.Add(tab);
        Save();
        if (wasActive) await SelectRemainingAsync();
    }

    private void RemoveLiveTab(Tab tab)
    {
        var other = space.Tabs.FirstOrDefault(t => t.Id == tab.SplitWith);
        if (other is not null) other.SplitWith = null;
        tab.SplitWith = null;
        space.Tabs.Remove(tab);
        if (views.Remove(tab.Id, out var page))
        {
            Pages.Children.Remove(page.View);
            page.Dispose();
        }
    }

    private async Task CloseTabAsync(Tab tab)
    {
        var visible = Active == tab || Active?.SplitWith == tab.Id;
        if (!IsPrivate && !IsAuxiliary && IsWeb(tab.Url))
        {
            State.Archive.Insert(0, new(tab, space.Id, DateTimeOffset.UtcNow));
            if (State.Archive.Count > 1000) State.Archive.RemoveAt(1000);
        }
        RemoveLiveTab(tab);
        Save();
        if (visible) await SelectRemainingAsync();
        if (IsAuxiliary && space.Tabs.Count == 0) Close();
    }

    private async Task SelectRemainingAsync()
    {
        var tab = Active ?? space.Tabs.FirstOrDefault(t => t.Id == space.Selected)
            ?? space.Tabs.OrderByDescending(t => t.LastActive).FirstOrDefault();
        if (tab is not null) await SelectTabAsync(tab);
        else
        {
            selected = null;
            space.Selected = null;
            ArrangePages(null, null);
            RenderToolbar();
            Save();
        }
    }

    private async Task SwitchSpaceAsync(Space next)
    {
        if (space == next) return;
        space = next;
        State.CurrentSpace = next.Id;
        selected = null;
        await SelectRemainingAsync();
        RenderSidebar();
    }

    private void AutoArchive()
    {
        if (State.AutoArchiveHours <= 0) return;
        var cutoff = DateTimeOffset.UtcNow.AddHours(-State.AutoArchiveHours);
        var changed = false;
        foreach (var current in State.Spaces)
        {
            var expired = current.Tabs.Where(t => t.Group == TabGroup.Today && t.LastActive < cutoff
                && t.Id != current.Selected && t.SplitWith is null).ToArray();
            foreach (var tab in expired)
            {
                if (IsWeb(tab.Url))
                    State.Archive.Insert(0, new(tab, current.Id, DateTimeOffset.UtcNow));
                current.Tabs.Remove(tab);
                if (views.Remove(tab.Id, out var page))
                {
                    Pages.Children.Remove(page.View);
                    page.Dispose();
                }
                changed = true;
            }
        }
        if (changed)
        {
            if (State.Archive.Count > 1000) State.Archive.RemoveRange(1000, State.Archive.Count - 1000);
            Save();
        }
    }

    private async Task NavigateTabAsync(Tab tab, string url)
    {
        if (!IsWeb(url) && url != "about:blank" &&
            !(Uri.TryCreate(url, UriKind.Absolute, out var file) && file.IsFile && !file.IsUnc)) return;
        tab.Url = url;
        if (selected != tab.Id) await SelectTabAsync(tab, navigate: false);
        try { await GetPage(tab).NavigateAsync(url); }
        catch (Exception error) { if (!closed) Report("Could not open page. " + error.Message); }
    }

    private async Task<Tab> OpenTabAsync(string url)
    {
        var tab = new Tab { Url = url, Home = url };
        space.Tabs.Add(tab);
        await SelectTabAsync(tab, navigate: false);
        await NavigateTabAsync(tab, url);
        return tab;
    }

    private async Task OpenAuxiliaryAsync(WindowKind targetKind, string? url = null)
    {
        var child = new MainWindow(new StateStore(null), dataRoot, targetKind, fixedProfile ?? space.Profile, privateContext: IsPrivate);
        child.Show();
        if (url is null) child.OpenCommandBar();
        else await child.OpenTabAsync(url);
    }

    internal async Task OpenExternalAsync(string url)
    {
        if (!IsWeb(url)) return;
        var host = new Uri(url).IdnHost;
        var rules = State.LinkRules.Where(rule => HostMatches(host, rule.Host)).OrderByDescending(rule => rule.Host.Length).ToArray();
        var matched = rules.Length > 0 ? 0 : -1;
        if (rules.Length > 0 && BrowserRules.IsAvailable)
        {
            try
            {
                matched = await BrowserRules.MatchingRouteAsync(url, rules.Select(r => new BrowserLinkMatch(r.Host)).ToArray()) ?? -1;
            }
            catch (Exception error) { Report("Could not load link routing rules. " + error.Message); }
        }
        var target = matched >= 0 && matched < rules.Length
            ? State.Spaces.FirstOrDefault(s => s.Id == rules[matched].Space)
            : null;
        if (target is not null) await SwitchSpaceAsync(target);
        await OpenTabAsync(url);
    }

    private static bool IsWeb(string url) => Uri.TryCreate(url, UriKind.Absolute, out var uri)
        && uri.Scheme is "https" or "http";

    private static bool HostMatches(string host, string rule) =>
        host.Equals(rule, StringComparison.OrdinalIgnoreCase)
        || host.EndsWith("." + rule, StringComparison.OrdinalIgnoreCase);
}
