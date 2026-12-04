using System.IO;
using System.Text.Json;

namespace Cra.Windows.State;

internal enum TabGroup { Today, Pinned, Favorite }
internal enum WindowKind { Main, Little, Private, Peek }

internal sealed class Tab
{
    public Guid Id { get; init; } = Guid.NewGuid();
    public string Url { get; set; } = "about:blank";
    public string Home { get; set; } = "about:blank";
    public string Title { get; set; } = "";
    public string? Name { get; set; }
    public TabGroup Group { get; set; }
    public Guid? Folder { get; set; }
    public Guid? SplitWith { get; set; }
    public DateTimeOffset LastActive { get; set; } = DateTimeOffset.UtcNow;
    public string Label => Name ?? (Title.Length == 0 ? (Url == "about:blank" ? "New tab" : Url) : Title);
}

internal sealed class Folder
{
    public Guid Id { get; init; } = Guid.NewGuid();
    public string Name { get; set; } = "Folder";
    public bool Expanded { get; set; } = true;
}

internal sealed class Space
{
    public Guid Id { get; init; } = Guid.NewGuid();
    public string Name { get; set; } = "Personal";
    public string Color { get; set; } = "#292036";
    public string Profile { get; set; } = "Default";
    public Guid? Selected { get; set; }
    public List<Tab> Tabs { get; init; } = [];
    public List<Folder> Folders { get; init; } = [];
}

internal sealed record Profile(string Key, string Name);
internal sealed record ArchiveEntry(Tab Tab, Guid Space, DateTimeOffset Closed);
internal sealed record HistoryEntry(string Url, string Title, string Profile, DateTimeOffset Visited);
internal sealed record Boost(string Host, string Css);
internal sealed record LinkRule(string Host, Guid Space);
internal sealed record Easel(Guid Id, string Name, string Content);

internal sealed class BrowserState
{
    public List<Space> Spaces { get; init; } = [new Space()];
    public List<Profile> Profiles { get; init; } = [new("Default", "Default")];
    public List<ArchiveEntry> Archive { get; init; } = [];
    public List<HistoryEntry> History { get; init; } = [];
    public List<Boost> Boosts { get; init; } = [];
    public List<LinkRule> LinkRules { get; init; } = [];
    public List<Easel> Easels { get; init; } = [];
    public Guid? CurrentSpace { get; set; }
    public int AutoArchiveHours { get; set; } = 12;
    public string SearchEngine { get; set; } = "google";
    public bool SidebarVisible { get; set; } = true;
    public bool DeveloperMode { get; set; }
    public bool BlockTrackers { get; set; } = true;
}

internal sealed class StateStore
{
    private static readonly JsonSerializerOptions Format = new(JsonSerializerDefaults.Web) { WriteIndented = true };
    private readonly string? path;

    public BrowserState State { get; }
    public string? LoadError { get; }
    public event Action? Changed;

    public StateStore(string? root)
    {
        path = root is null ? null : Path.Combine(root, "windows-sidebar.json");
        if (path is not null && File.Exists(path))
        {
            try
            {
                State = JsonSerializer.Deserialize<BrowserState>(File.ReadAllText(path), Format)
                    ?? throw new JsonException("Empty browser state");
            }
            catch (Exception error) when (error is IOException or JsonException)
            {
                LoadError = error.Message;
                State = new();
                // Preserve the original until the user fixes or moves it.
                path = null;
            }
        }
        else
        {
            State = new();
        }

        if (State.Spaces.Count == 0) State.Spaces.Add(new());
        if (State.Profiles.Count == 0) State.Profiles.Add(new("Default", "Default"));
    }

    public void Save()
    {
        if (path is not null)
        {
            var pending = path + ".tmp";
            File.WriteAllText(pending, JsonSerializer.Serialize(State, Format));
            File.Move(pending, path, overwrite: true);
        }

        Changed?.Invoke();
    }
}
