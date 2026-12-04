using System.Diagnostics;
using System.IO;

namespace Cra.Windows.Browser;

internal sealed class TrackerBlocklist(IEnumerable<string> domains)
{
    private readonly HashSet<string> hosts = domains
        .Select(line => line.Trim())
        .Where(line => line.Length > 0 && !line.StartsWith('#'))
        .ToHashSet(StringComparer.OrdinalIgnoreCase);

    public static Lazy<TrackerBlocklist> Bundled { get; } = new(Load);

    public bool IsEmpty => hosts.Count == 0;

    public bool ShouldBlock(Uri site, Uri request)
    {
        var documentHost = site.IdnHost.TrimEnd('.');
        var requestHost = request.IdnHost.TrimEnd('.');
        if (documentHost.Equals(requestHost, StringComparison.OrdinalIgnoreCase))
            return false;

        var suffix = requestHost;
        while (suffix.Length != 0)
        {
            if (hosts.Contains(suffix))
                return !documentHost.Equals(suffix, StringComparison.OrdinalIgnoreCase)
                    && !documentHost.EndsWith("." + suffix, StringComparison.OrdinalIgnoreCase);

            var separator = suffix.IndexOf('.');
            if (separator < 0)
                break;

            suffix = suffix[(separator + 1)..];
        }

        return false;
    }

    private static TrackerBlocklist Load()
    {
        var path = Path.Combine(AppContext.BaseDirectory, "Browser", "Blocklist", "domains.txt");
        try
        {
            return new TrackerBlocklist(File.ReadLines(path));
        }
        catch (Exception exception) when (exception is IOException or UnauthorizedAccessException)
        {
            Trace.TraceWarning($"Cra tracker blocklist could not be read: {exception.Message}");
            return new TrackerBlocklist([]);
        }
    }
}
