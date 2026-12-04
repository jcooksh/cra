using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.Json;

namespace Cra.Windows.Core;

internal sealed record BrowserLinkMatch(string Text, bool Exact = false);
internal sealed record ArcSidebarItem(string Title, string? Url, IReadOnlyList<ArcSidebarItem> Children, bool Split);
internal sealed record ArcSidebarSpace(string Title, string? Profile, string? Color, IReadOnlyList<ArcSidebarItem> Favorites,
    IReadOnlyList<ArcSidebarItem> Pinned, IReadOnlyList<ArcSidebarItem> Today);
internal sealed record ArcArchivedTab(string Title, string Url, DateTimeOffset ArchivedAt, string? SpaceTitle);
internal sealed record ArcSidebarImport(IReadOnlyList<ArcSidebarSpace> Spaces, IReadOnlyList<ArcArchivedTab> Archive);

internal static class BrowserRules
{
    private static readonly string Executable = Path.Combine(AppContext.BaseDirectory, "Core", "CraCore.exe");
    private static readonly JsonSerializerOptions Protocol = new(JsonSerializerDefaults.Web);
    private static readonly SemaphoreSlim Gate = new(1, 1);
    private static Process? process;

    public static bool IsAvailable => File.Exists(Executable);

    public static async Task<string?> ResolveAddressAsync(string input, string searchEngine = "google")
    {
        var text = input.Trim();
        if (text.Length >= 3 && char.IsAsciiLetter(text[0]) && text[1] == ':' && text[2] is '\\' or '/')
            return new Uri(text).AbsoluteUri;
        if (text.StartsWith(@"\\", StringComparison.Ordinal) && Uri.TryCreate(text, UriKind.Absolute, out var networkPath))
            return networkPath.AbsoluteUri;
        return (await SendAsync(new("resolveAddress", text, searchEngine))).Address;
    }

    public static async Task<bool> OpensNewTabAsync(string target, string pinnedAddress) =>
        (await SendAsync(new("opensNewTab", target, pinnedAddress))).Decision == true;

    public static async Task<bool> LinkLeavesHostAsync(string target, string currentAddress) =>
        (await SendAsync(new("linkLeavesHost", target, currentAddress))).Decision == true;

    public static async Task<int?> MatchingRouteAsync(string address, IReadOnlyList<BrowserLinkMatch> routes) =>
        (await SendAsync(new("matchingRoute", address, Routes: routes))).Route;

    public static async Task<string> DisplayAddressAsync(string address) =>
        (await SendAsync(new("displayAddress", address))).Address ?? address;

    public static async Task<ArcSidebarImport> ImportArcAsync(string sidebarPath, string? archivePath = null)
    {
        var sidebar = Convert.ToBase64String(await File.ReadAllBytesAsync(sidebarPath));
        var archive = archivePath is null ? null : Convert.ToBase64String(await File.ReadAllBytesAsync(archivePath));
        return (await SendAsync(new("importArc", sidebar, archive), TimeSpan.FromSeconds(30))).Imported
            ?? throw new IOException("Cra Core did not return an Arc sidebar.");
    }

    private static async Task<Reply> SendAsync(Request request, TimeSpan? timeout = null)
    {
        await Gate.WaitAsync().ConfigureAwait(false);
        try
        {
            if (process is null || process.HasExited)
            {
                process?.Dispose();
                process = StartHelper();
            }

            using var deadline = new CancellationTokenSource(timeout ?? TimeSpan.FromSeconds(5));
            var line = JsonSerializer.Serialize(request, Protocol);
            await process.StandardInput.WriteLineAsync(line.AsMemory(), deadline.Token).ConfigureAwait(false);
            await process.StandardInput.FlushAsync(deadline.Token).ConfigureAwait(false);
            var result = await process.StandardOutput.ReadLineAsync(deadline.Token).ConfigureAwait(false);
            var reply = result is null ? null : JsonSerializer.Deserialize<Reply>(result, Protocol);
            if (reply is null || reply.Error is not null)
                throw new IOException(reply?.Error ?? "Cra Core closed its response stream.");
            return reply;
        }
        catch
        {
            StopHelper();
            throw;
        }
        finally
        {
            Gate.Release();
        }
    }

    private static Process StartHelper()
    {
        var start = new ProcessStartInfo(Executable)
        {
            CreateNoWindow = true,
            UseShellExecute = false,
            WorkingDirectory = Path.GetDirectoryName(Executable)!,
            RedirectStandardInput = true,
            RedirectStandardOutput = true,
            StandardInputEncoding = new UTF8Encoding(encoderShouldEmitUTF8Identifier: false),
            StandardOutputEncoding = Encoding.UTF8,
        };
        // The companion ships with its runtime. Keep developer tools off its DLL search path.
        start.Environment["PATH"] = Environment.SystemDirectory;
        return Process.Start(start) ?? throw new IOException("Cra Core could not start.");
    }

    private static void StopHelper()
    {
        var previous = process;
        process = null;
        if (previous is null) return;
        try
        {
            if (!previous.HasExited) previous.Kill();
        }
        catch (InvalidOperationException)
        {
            // The helper exited while handling the failing request.
        }
        finally
        {
            previous.Dispose();
        }
    }

    private sealed record Request(string Operation, string Input, string? Context = null, IReadOnlyList<BrowserLinkMatch>? Routes = null);
    private sealed record Reply(string? Address, bool? Decision, int? Route, ArcSidebarImport? Imported, string? Error);
}
