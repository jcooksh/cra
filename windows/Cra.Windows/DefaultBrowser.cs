using System.Diagnostics;
using Microsoft.Win32;

namespace Cra.Windows;

internal static class DefaultBrowser
{
    private const string ClientKey = @"Software\Clients\StartMenuInternet\Cra";
    private const string ProgId = "Cra.Url";

    public static void ShowSettings()
    {
        var binary = Environment.ProcessPath ?? throw new InvalidOperationException("Cra’s executable path could not be located.");
        var command = $"\"{binary}\" \"%1\"";

        using (var client = Registry.CurrentUser.CreateSubKey(ClientKey))
        {
            client.SetValue("", "Cra");
            using var icon = client.CreateSubKey("DefaultIcon");
            icon.SetValue("", binary + ",0");
            using var launch = client.CreateSubKey(@"shell\open\command");
            launch.SetValue("", $"\"{binary}\"");
            using var caps = client.CreateSubKey("Capabilities");
            caps.SetValue("ApplicationName", "Cra");
            caps.SetValue("ApplicationDescription", "Cra web browser");
            caps.SetValue("ApplicationIcon", binary + ",0");
            using var associations = caps.CreateSubKey("URLAssociations");
            associations.SetValue("https", ProgId);
            associations.SetValue("http", ProgId);
        }

        using (var protocol = Registry.CurrentUser.CreateSubKey(@"Software\Classes\" + ProgId))
        {
            protocol.SetValue("", "Cra URL");
            protocol.SetValue("URL Protocol", "");
            using var icon = protocol.CreateSubKey("DefaultIcon");
            icon.SetValue("", binary + ",0");
            using var open = protocol.CreateSubKey(@"shell\open\command");
            open.SetValue("", command);
        }

        using (var registered = Registry.CurrentUser.CreateSubKey(@"Software\RegisteredApplications"))
            registered.SetValue("Cra", ClientKey + @"\Capabilities");
        Process.Start(new ProcessStartInfo("ms-settings:defaultapps?registeredAppUser=Cra") { UseShellExecute = true });
    }
}
