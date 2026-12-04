using System.Diagnostics;
using System.Reflection;
using Velopack;

namespace Cra.Windows.Updates;

internal static class WindowsUpdates
{
    private static readonly CancellationTokenSource Shutdown = new();
    private static UpdateManager? manager;
    private static Action<string>? reportStatus;
    private static int checking;

    public static void Initialize() => VelopackApp.Build().Run();

    public static void Start(Action<string> report)
    {
        reportStatus = report;
        var metadata = typeof(WindowsUpdates).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>();
        var publicKey = metadata.FirstOrDefault(attribute => attribute.Key == "CraWindowsUpdatePublicKey")?.Value;
        var baseUrl = metadata.FirstOrDefault(attribute => attribute.Key == "CraWindowsUpdateBaseUrl")?.Value;
        if (string.IsNullOrEmpty(publicKey) ||
            !Uri.TryCreate(baseUrl, UriKind.Absolute, out var url) ||
            (url.Scheme != Uri.UriSchemeHttps && !(url.IsLoopback && url.Scheme == Uri.UriSchemeHttp)))
        {
            return;
        }

        manager = new UpdateManager(new SignedUpdateSource(url, Convert.FromBase64String(publicKey)));
        if (manager.IsInstalled)
            _ = CheckPeriodicallyAsync();
    }

    public static Task CheckAsync() => CheckAsync(interactive: true);

    public static void ApplyPending()
    {
        Shutdown.Cancel();
        try
        {
            if (manager?.UpdatePendingRestart is { } pending)
                manager.WaitExitThenApplyUpdates(pending, silent: true, restart: false);
        }
        catch (Exception error)
        {
            // Velopack retries a prepared update at the next startup.
            Trace.TraceError("Cra could not apply the downloaded update: {0}", error);
        }
    }

    private static async Task CheckPeriodicallyAsync()
    {
        try
        {
            using var timer = new PeriodicTimer(TimeSpan.FromHours(4));
            do
            {
                await CheckAsync(interactive: false);
            } while (await timer.WaitForNextTickAsync(Shutdown.Token));
        }
        catch (OperationCanceledException) when (Shutdown.IsCancellationRequested)
        {
        }
    }

    private static async Task CheckAsync(bool interactive)
    {
        if (manager is not { IsInstalled: true } updater)
        {
            if (interactive)
                reportStatus?.Invoke("Install Cra using its setup file to receive updates.");
            return;
        }
        if (Interlocked.Exchange(ref checking, 1) != 0)
            return;

        try
        {
            if (updater.UpdatePendingRestart is { } pending)
            {
                reportStatus?.Invoke($"Cra {pending.Version} will install when you close Cra.");
                return;
            }

            if (interactive)
                reportStatus?.Invoke("Checking for Cra updates…");
            var update = await updater.CheckForUpdatesAsync();
            if (update is null)
            {
                if (interactive)
                    reportStatus?.Invoke("Cra is up to date.");
                return;
            }

            await updater.DownloadUpdatesAsync(update, cancelToken: Shutdown.Token);
            if (!Shutdown.IsCancellationRequested)
                reportStatus?.Invoke($"Cra {update.TargetFullRelease.Version} will install when you close Cra.");
        }
        catch (OperationCanceledException) when (Shutdown.IsCancellationRequested)
        {
        }
        catch (Exception error)
        {
            Trace.TraceError("Cra update failed: {0}", error);
            if (interactive)
                reportStatus?.Invoke("Cra couldn’t check for or download an update.");
        }
        finally
        {
            Interlocked.Exchange(ref checking, 0);
        }
    }
}
