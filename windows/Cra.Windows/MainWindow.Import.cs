using System.IO;
using System.Net;
using System.Text.RegularExpressions;
using System.Windows;
using Cra.Windows.Core;
using Cra.Windows.State;
using Microsoft.Win32;

namespace Cra.Windows;

public partial class MainWindow
{
    // Netscape bookmarks exports put each URL and label in an A element.
    private static readonly Regex Bookmarks = new(
        "<A\\b[^>]*?\\bHREF\\s*=\\s*[\"']([^\"']+)[\"'][^>]*>(.*?)</A>",
        RegexOptions.IgnoreCase | RegexOptions.Singleline,
        TimeSpan.FromSeconds(2));

    private void ImportBookmarks()
    {
        var picker = new OpenFileDialog { Title = "Open exported bookmarks", Filter = "Bookmarks (*.html;*.htm)|*.html;*.htm" };
        if (picker.ShowDialog(this) != true) return;
        try
        {
            if (new FileInfo(picker.FileName).Length > 32 * 1024 * 1024)
                throw new IOException("Bookmark file exceeds 32 MB.");
            var text = File.ReadAllText(picker.FileName);
            var existing = space.Tabs.Select(t => t.Home).ToHashSet(StringComparer.Ordinal);
            var imported = new List<Tab>();
            foreach (Match bookmark in Bookmarks.Matches(text))
            {
                var address = WebUtility.HtmlDecode(bookmark.Groups[1].Value).Trim();
                if (!IsWeb(address) || !existing.Add(address)) continue;
                var name = WebUtility.HtmlDecode(bookmark.Groups[2].Value).Trim();
                imported.Add(new() { Url = address, Home = address, Name = name.Length > 0 ? name : null, Group = TabGroup.Pinned });
            }
            space.Tabs.AddRange(imported);
            Save();
            Report($"Imported {imported.Count} bookmarks.");
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or RegexMatchTimeoutException)
        {
            Report("Could not import bookmarks. " + error.Message);
        }
    }

    private async Task ImportArcAsync()
    {
        var picker = new OpenFileDialog { Title = "Open Arc sidebar export", Filter = "Arc sidebar JSON (*.json)|*.json" };
        if (picker.ShowDialog(this) != true) return;
        var archivePath = Path.Combine(Path.GetDirectoryName(picker.FileName)!, "StorableArchive.json");
        try
        {
            var imported = await BrowserRules.ImportArcAsync(picker.FileName, File.Exists(archivePath) ? archivePath : null);
            if (closed) return;
            var profiles = new Dictionary<string, Profile>(StringComparer.Ordinal);
            var count = 0;
            foreach (var entry in imported.Spaces)
            {
                var target = State.Spaces.FirstOrDefault(s => s.Name.Equals(entry.Title, StringComparison.OrdinalIgnoreCase));
                if (target is null)
                {
                    target = new Space { Name = entry.Title };
                    if (entry.Color?.Length == 7 && entry.Color[0] == '#' && entry.Color[1..].All(Uri.IsHexDigit))
                        target.Color = entry.Color;
                    if (entry.Profile is { } sourceProfile)
                    {
                        if (!profiles.TryGetValue(sourceProfile, out var profile))
                        {
                            profile = new Profile("Cra-" + Guid.NewGuid().ToString("N"), "Arc " + sourceProfile);
                            profiles.Add(sourceProfile, profile);
                            State.Profiles.Add(profile);
                        }
                        target.Profile = profile.Key;
                    }
                    State.Spaces.Add(target);
                }

                var existing = target.Tabs.Select(t => t.Home).ToHashSet(StringComparer.Ordinal);
                ImportArcItems(entry.Favorites, target, TabGroup.Favorite, existing);
                ImportArcItems(entry.Pinned, target, TabGroup.Pinned, existing);
                ImportArcItems(entry.Today, target, TabGroup.Today, existing);
                count++;
            }

            foreach (var entry in imported.Archive.Where(a => IsWeb(a.Url)))
            {
                if (State.Archive.Any(a => a.Tab.Url == entry.Url && a.Closed == entry.ArchivedAt)) continue;
                var source = State.Spaces.FirstOrDefault(s => s.Name == entry.SpaceTitle);
                var tab = new Tab { Url = entry.Url, Home = entry.Url, Title = entry.Title };
                State.Archive.Add(new(tab, source?.Id ?? space.Id, entry.ArchivedAt));
            }
            var archive = State.Archive.OrderByDescending(entry => entry.Closed).Take(1000).ToArray();
            State.Archive.Clear();
            State.Archive.AddRange(archive);
            Save();
            Report($"Imported {count} Arc spaces.");
        }
        catch (Exception error)
        {
            Report("Could not import Arc sidebar. " + error.Message);
        }
    }

    private static void ImportArcItems(IReadOnlyList<ArcSidebarItem> items, Space space, TabGroup group,
        HashSet<string> existing, Folder? folder = null)
    {
        foreach (var item in items)
        {
            if (item.Url is { } url)
            {
                if (!IsWeb(url) || !existing.Add(url)) continue;
                space.Tabs.Add(new Tab { Url = url, Home = url, Title = item.Title, Group = group, Folder = folder?.Id });
                continue;
            }

            if (item.Split)
            {
                var firstIndex = space.Tabs.Count;
                ImportArcItems(item.Children, space, group, existing, folder);
                if (space.Tabs.Count == firstIndex + 2)
                {
                    var first = space.Tabs[firstIndex];
                    var second = space.Tabs[firstIndex + 1];
                    first.SplitWith = second.Id;
                    second.SplitWith = first.Id;
                }
                continue;
            }

            if (group == TabGroup.Pinned && folder is null)
            {
                var pinnedFolder = space.Folders.FirstOrDefault(f => f.Name == item.Title);
                if (pinnedFolder is null)
                {
                    pinnedFolder = new Folder { Name = item.Title };
                    space.Folders.Add(pinnedFolder);
                }
                ImportArcItems(item.Children, space, group, existing, pinnedFolder);
            }
            else
            {
                ImportArcItems(item.Children, space, group, existing, folder);
            }
        }
    }

}
