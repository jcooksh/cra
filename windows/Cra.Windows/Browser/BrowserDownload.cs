using Microsoft.Web.WebView2.Core;

namespace Cra.Windows.Browser;

public sealed class BrowserDownload : EventArgs
{
    private readonly CoreWebView2DownloadOperation operation;

    internal BrowserDownload(CoreWebView2DownloadOperation operation, bool isPrivate)
    {
        this.operation = operation;
        IsPrivate = isPrivate;
        Url = operation.Uri;
        Refresh();
        operation.StateChanged += StateChanged;
        operation.BytesReceivedChanged += StateChanged;
    }

    public bool IsPrivate { get; }
    public string Url { get; }
    public string Path { get; private set; } = "";
    public CoreWebView2DownloadState State { get; private set; }
    public long BytesReceived { get; private set; }
    public ulong? TotalBytes { get; private set; }
    public double? Progress => TotalBytes is > 0 ? Math.Clamp((double)BytesReceived / TotalBytes.Value, 0, 1) : null;

    public event EventHandler? Updated;

    public void Cancel()
    {
        if (State == CoreWebView2DownloadState.InProgress)
            operation.Cancel();
    }

    private void Refresh()
    {
        Path = operation.ResultFilePath;
        State = operation.State;
        BytesReceived = operation.BytesReceived;
        TotalBytes = operation.TotalBytesToReceive;
    }

    private void StateChanged(object? sender, object args)
    {
        Refresh();
        if (State != CoreWebView2DownloadState.InProgress && !operation.CanResume)
        {
            operation.StateChanged -= StateChanged;
            operation.BytesReceivedChanged -= StateChanged;
        }

        Updated?.Invoke(this, EventArgs.Empty);
    }
}
