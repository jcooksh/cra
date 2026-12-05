#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <oleacc.h>
#include <uiautomation.h>
#include <wrl/client.h>

#include <cstdio>
#include <cwchar>
#include <string>

#pragma comment(lib, "oleacc.lib")
#pragma comment(lib, "oleaut32.lib")
#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "uiautomationcore.lib")

using Microsoft::WRL::ComPtr;

namespace {

VARIANT Child(long index = CHILDID_SELF) {
    VARIANT child = {};
    child.vt = VT_I4;
    child.lVal = index;
    return child;
}

ComPtr<IAccessible> Root(HWND window) {
    ComPtr<IAccessible> root;
    AccessibleObjectFromWindow(window, OBJID_CLIENT, IID_PPV_ARGS(&root));
    return root;
}

long Role(IAccessible *element) {
    VARIANT role = {};
    return SUCCEEDED(element->get_accRole(Child(), &role)) && role.vt == VT_I4 ? role.lVal : -1;
}

ComPtr<IAccessible> Find(IAccessible *root, const wchar_t *label, long role, int depth = 0) {
    if (!root || depth == 24) return nullptr;
    BSTR text = nullptr;
    root->get_accName(Child(), &text);
    const bool match = text && wcscmp(text, label) == 0;
    SysFreeString(text);
    if (match && Role(root) == role) return root;
    long count = 0;
    root->get_accChildCount(&count);
    for (long index = 1; index <= count; ++index) {
        ComPtr<IDispatch> child;
        if (SUCCEEDED(root->get_accChild(Child(index), &child)) && child) {
            ComPtr<IAccessible> node;
            if (SUCCEEDED(child.As(&node))) {
                auto found = Find(node.Get(), label, role, depth + 1);
                if (found) return found;
            }
        }
    }
    return nullptr;
}

HWND HostWindow(DWORD process) {
    for (HWND current = GetTopWindow(nullptr); current; current = GetWindow(current, GW_HWNDNEXT)) {
        DWORD owner = 0;
        GetWindowThreadProcessId(current, &owner);
        if (owner != process || !IsWindowVisible(current)) continue;
        wchar_t title[100] = {};
        GetWindowTextW(current, title, ARRAYSIZE(title));
        if (wcscmp(title, L"Cra Links accessibility fixture") == 0) return current;
    }
    return nullptr;
}

long State(IAccessible *element) {
    VARIANT state = {};
    return SUCCEEDED(element->get_accState(Child(), &state)) && state.vt == VT_I4 ? state.lVal : -1;
}

bool UIAControl(HWND window, const wchar_t *name, CONTROLTYPEID expected) {
    ComPtr<IUIAutomation> automation;
    if (FAILED(CoCreateInstance(CLSID_CUIAutomation, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&automation)))) return false;
    ComPtr<IUIAutomationElement> root;
    if (FAILED(automation->ElementFromHandle(window, &root)) || !root) return false;
    VARIANT label = {};
    label.vt = VT_BSTR;
    label.bstrVal = SysAllocString(name);
    ComPtr<IUIAutomationCondition> nameCondition;
    const HRESULT result = automation->CreatePropertyCondition(UIA_NamePropertyId, label, &nameCondition);
    VariantClear(&label);
    if (FAILED(result)) return false;
    VARIANT role = {};
    role.vt = VT_I4;
    role.lVal = expected;
    ComPtr<IUIAutomationCondition> typeCondition;
    ComPtr<IUIAutomationCondition> condition;
    if (FAILED(automation->CreatePropertyCondition(UIA_ControlTypePropertyId, role, &typeCondition)) ||
        FAILED(automation->CreateAndCondition(nameCondition.Get(), typeCondition.Get(), &condition))) return false;
    ComPtr<IUIAutomationElement> element;
    CONTROLTYPEID type = 0;
    return SUCCEEDED(root->FindFirst(TreeScope_Descendants, condition.Get(), &element)) && element &&
        SUCCEEDED(element->get_CurrentControlType(&type)) && type == expected;
}

bool Check(bool passed, const char *message) {
    fprintf(stdout, "%s %s\n", passed ? "PASS" : "FAIL", message);
    fflush(stdout);
    return passed;
}

int Inspect(DWORD process) {
    HWND window = HostWindow(process);
    auto root = Root(window);
    if (!Check(window && root, "an external Windows client discovers the original Links pane")) return 1;

    auto titled = Find(root.Get(), L"Choose where links open inside Cra.", ROLE_SYSTEM_STATICTEXT);
    BSTR help = nullptr;
    if (titled) titled->get_accHelp(Child(), &help);
    bool success = Check(titled && Role(titled.Get()) == ROLE_SYSTEM_STATICTEXT && help &&
                         wcsstr(help, L"Send links from other apps"),
                         "MSAA exposes the original route description and help");
    SysFreeString(help);

    const wchar_t *name = L"Switch to links opened in new tabs";
    auto checkbox = Find(root.Get(), name, ROLE_SYSTEM_CHECKBUTTON);
    success &= Check(checkbox && Role(checkbox.Get()) == ROLE_SYSTEM_CHECKBUTTON && State(checkbox.Get()) >= 0 &&
                     (State(checkbox.Get()) & (STATE_SYSTEM_CHECKED | STATE_SYSTEM_OFFSCREEN)) ==
                         (STATE_SYSTEM_CHECKED | STATE_SYSTEM_OFFSCREEN),
                     "MSAA exposes the original checked setting outside the visible scroll area");

    // MSAA TakeFocus uses the normal responder and scroll paths of the hosted view.
    success &= Check(checkbox && SUCCEEDED(checkbox->accSelect(SELFLAG_TAKEFOCUS, Child())) &&
                     (State(checkbox.Get()) & STATE_SYSTEM_FOCUSED) &&
                     !(State(checkbox.Get()) & STATE_SYSTEM_OFFSCREEN),
                     "an assistive client scrolls and focuses the original checkbox");
    success &= Check(UIAControl(window, name, UIA_CheckBoxControlTypeId),
                     "UI Automation discovers the same original checkbox by its name and role");
    success &= Check(checkbox && SUCCEEDED(checkbox->accDoDefaultAction(Child())) &&
                     State(checkbox.Get()) >= 0 && !(State(checkbox.Get()) & STATE_SYSTEM_CHECKED),
                     "the external client's default action toggles the original setting");

    auto airTraffic = Find(root.Get(), L"Air Traffic Control…", ROLE_SYSTEM_PUSHBUTTON);
    HWND sheet = nullptr;
    ComPtr<IAccessible> dismiss;
    ComPtr<IAccessible> addRoute;
    if (airTraffic && Role(airTraffic.Get()) == ROLE_SYSTEM_PUSHBUTTON &&
        SUCCEEDED(airTraffic->accDoDefaultAction(Child()))) {
        for (int attempt = 0; attempt < 40 && (!dismiss || !addRoute); ++attempt) {
            for (HWND child = GetTopWindow(nullptr); child; child = GetWindow(child, GW_HWNDNEXT)) {
                if (GetWindow(child, GW_OWNER) == window && IsWindowVisible(child)) {
                    auto sheetRoot = Root(child);
                    auto close = Find(sheetRoot.Get(), L"Close", ROLE_SYSTEM_PUSHBUTTON);
                    auto add = Find(sheetRoot.Get(), L"New Route", ROLE_SYSTEM_PUSHBUTTON);
                    if (close && add) {
                        sheet = child;
                        dismiss = close;
                        addRoute = add;
                        break;
                    }
                }
            }
            if (!sheet) Sleep(50);
        }
    }
    success &= Check(sheet && dismiss && Role(dismiss.Get()) == ROLE_SYSTEM_PUSHBUTTON && addRoute,
                     "the original sheet exposes its explicitly named Close button and New Route action");
    success &= Check(addRoute && SUCCEEDED(addRoute->accDoDefaultAction(Child())) &&
                     dismiss && SUCCEEDED(dismiss->accDoDefaultAction(Child())),
                     "the client operates the original New Route and Close buttons");
    if (dismiss) {
        for (int attempt = 0; attempt < 40 && IsWindowVisible(sheet); ++attempt) Sleep(50);
        const long state = State(dismiss.Get());
        success &= Check(!IsWindowVisible(sheet) && (state < 0 || (state & STATE_SYSTEM_INVISIBLE)) &&
                         FAILED(dismiss->accDoDefaultAction(Child())),
                         "dismissing a sheet hides and disables its accessible objects");
    }
    return success ? 0 : 1;
}

} // namespace

int wmain(int argc, wchar_t **argv) {
    if (argc != 2) return 2;
    const DWORD process = wcstoul(argv[1], nullptr, 10);
    if (!process || process == GetCurrentProcessId()) return 2;
    if (FAILED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED))) return 2;
    const int status = Inspect(process);
    CoUninitialize();
    return status;
}
