[CmdletBinding()]
param(
    [Parameter(Mandatory)][int] $BrowserPid,
    [string] $ItemName = 'Open Link in Little Window'
)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName Accessibility
# Chromium Views popup items expose the native MSAA tree even when the UI
# Automation tree under the external Cra window has no menu items.
Add-Type -ReferencedAssemblies Accessibility -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
using Accessibility;
public static class CraHostedPopup {
    private delegate bool EnumWindow(IntPtr hwnd, IntPtr context);
    [DllImport("user32.dll")] private static extern bool EnumWindows(EnumWindow callback, IntPtr context);
    [DllImport("user32.dll")] private static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] private static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] private static extern IntPtr GetWindow(IntPtr h, uint cmd);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] private static extern int GetClassName(IntPtr h, StringBuilder name, int capacity);
    [DllImport("oleacc.dll")] private static extern int AccessibleObjectFromWindow(IntPtr h, uint id, ref Guid iid, [MarshalAs(UnmanagedType.Interface)] out IAccessible obj);
    [DllImport("oleacc.dll")] private static extern int AccessibleChildren(IAccessible obj,int start,int count,[Out,MarshalAs(UnmanagedType.LPArray, SizeParamIndex=2)] object[] children,out int obtained);
    private static bool OwnedBy(IntPtr h,uint expected) {
        uint pid; return h!=IntPtr.Zero && GetWindowThreadProcessId(h,out pid)!=0 && pid==expected;
    }
    private static string ClassName(IntPtr h) {
        var text=new StringBuilder(128); GetClassName(h,text,text.Capacity); return text.ToString();
    }
    public static IntPtr Find(uint expected) {
        IntPtr popup=IntPtr.Zero;
        EnumWindows((h,context) => {
            IntPtr owner=GetWindow(h,4);
            if(!OwnedBy(h,expected) || !IsWindowVisible(h) || !OwnedBy(owner,expected)) return true;
            if(ClassName(owner)!="CraFrameworkWindow" || !ClassName(h).StartsWith("Chrome_WidgetWin_")) return true;
            popup=h; return false;
        },IntPtr.Zero);
        return popup;
    }
    private static bool InvokeItem(IAccessible node, object child, string name) {
        string label=null;
        try { label=node.get_accName(child); } catch (COMException) { }
        if(label!=name) return false;
        int state=Convert.ToInt32(node.get_accState(child));
        if((state & 0x18001)!=0) return false;
        node.accDoDefaultAction(child);
        return true;
    }
    private static bool Visit(IAccessible node,string name,int depth) {
        if(depth>5 || node==null) return false;
        if(InvokeItem(node,0,name)) return true;
        int count=Math.Min(node.accChildCount,100), obtained;
        if(count<=0) return false;
        var children=new object[count];
        if(AccessibleChildren(node,0,count,children,out obtained)<0) return false;
        for(int i=0;i<obtained;i++) {
            IAccessible child=children[i] as IAccessible;
            if(child!=null ? Visit(child,name,depth+1) : children[i] is int && InvokeItem(node,children[i],name)) return true;
        }
        return false;
    }
    public static bool Invoke(IntPtr popup,string label) {
        IAccessible menu;
        Guid iid=new Guid("618736e0-3c3d-11cf-810c-00aa00389b71");
        return AccessibleObjectFromWindow(popup,unchecked((uint)-4),ref iid,out menu)==0 && Visit(menu,label,0);
    }
}
'@

$deadline = (Get-Date).AddSeconds(6)
do {
    $popup = [CraHostedPopup]::Find($BrowserPid)
    if ($popup -ne [IntPtr]::Zero) {
        try {
            if ([CraHostedPopup]::Invoke($popup, $ItemName)) {
                Write-Host "Invoked the exact named item in the owned Chromium popup: $ItemName"
                exit 0
            }
        } catch {
            if ($_.Exception.InnerException -isnot [Runtime.InteropServices.COMException]) { throw }
        }
    }
    Start-Sleep -Milliseconds 120
} while ((Get-Date) -lt $deadline)
throw "The exact owned Chromium popup item was unavailable: $ItemName"
