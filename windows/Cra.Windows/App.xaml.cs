using System.IO;
using System.IO.Pipes;
using System.Security.Cryptography;
using System.Text;
using System.Windows;
using Cra.Windows.State;
using Cra.Windows.Updates;

namespace Cra.Windows;

public partial class App : Application
{
    private Mutex? session;
    private readonly CancellationTokenSource sessionStopping = new();

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        var dataRoot = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Cra", "Data");
        var rootIndex = Array.IndexOf(e.Args, "--data-root");
        if (rootIndex >= 0 && rootIndex + 1 < e.Args.Length)
            dataRoot = Path.GetFullPath(e.Args[rootIndex + 1]);

        var sessionId = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(dataRoot.ToUpperInvariant())));
        var address = e.Args.FirstOrDefault(IsExternalAddress);
        var pipeName = "Cra-" + sessionId;
        session = new Mutex(initiallyOwned: true, "Local\\Cra-" + sessionId, out var created);
        if (!created)
        {
            session.Dispose();
            session = null;
            if (address is not null) SendAddress(pipeName, address);
            Shutdown();
            return;
        }

        Directory.CreateDirectory(dataRoot);
        var store = new StateStore(dataRoot);
        var window = new MainWindow(store, dataRoot, WindowKind.Main);
        MainWindow = window;
        window.Show();
        _ = ReadAddressesAsync(pipeName, window);
        WindowsUpdates.Start(window.ReportUpdate);
        if (store.LoadError is { } error) window.ReportUpdate("Could not read saved tabs. Changes are temporary. " + error);

        var smokeIndex = Array.IndexOf(e.Args, "--smoke");
        if (smokeIndex >= 0 && smokeIndex + 1 < e.Args.Length)
        {
            _ = window.RunSmokeAsync(e.Args[smokeIndex + 1]);
            return;
        }

        if (address is not null) _ = window.OpenExternalAsync(address);
    }

    private static bool IsExternalAddress(string text) => text.Length <= 16_384
        && Uri.TryCreate(text, UriKind.Absolute, out var uri) && uri.Scheme is "http" or "https";

    private static void SendAddress(string pipeName, string address)
    {
        try
        {
            using var pipe = new NamedPipeClientStream(".", pipeName, PipeDirection.Out);
            pipe.Connect(1_000);
            using var writer = new StreamWriter(pipe, Encoding.UTF8);
            writer.WriteLine(new Uri(address).AbsoluteUri);
        }
        catch (Exception error) when (error is IOException or TimeoutException or UnauthorizedAccessException)
        {
            // The existing browser may be exiting.
        }
    }

    private async Task ReadAddressesAsync(string pipeName, MainWindow window)
    {
        try
        {
            while (!sessionStopping.IsCancellationRequested)
            {
                using var pipe = new NamedPipeServerStream(pipeName, PipeDirection.In, 1,
                    PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
                await pipe.WaitForConnectionAsync(sessionStopping.Token);
                using var deadline = CancellationTokenSource.CreateLinkedTokenSource(sessionStopping.Token);
                deadline.CancelAfter(TimeSpan.FromSeconds(1));
                using var reader = new StreamReader(pipe, Encoding.UTF8);
                var limit = new char[16_385];
                int count;
                try { count = await reader.ReadBlockAsync(limit.AsMemory(), deadline.Token); }
                catch (OperationCanceledException) { continue; }
                var address = new string(limit, 0, count).Trim();
                if (!IsExternalAddress(address)) continue;
                if (window.WindowState == WindowState.Minimized) window.WindowState = WindowState.Normal;
                window.Activate();
                await window.OpenExternalAsync(address);
            }
        }
        catch (OperationCanceledException) when (sessionStopping.IsCancellationRequested)
        {
        }
    }

    protected override void OnExit(ExitEventArgs e)
    {
        sessionStopping.Cancel();
        if (session is not null)
        {
            session.ReleaseMutex();
            session.Dispose();
            WindowsUpdates.ApplyPending();
        }
        base.OnExit(e);
    }
}
