#define WIN32_LEAN_AND_MEAN
#define COBJMACROS
#include <windows.h>
#include <shobjidl.h>
#include "WinHost.h"

#pragma comment(lib, "ole32.lib")
#pragma comment(lib, "shell32.lib")
#pragma comment(lib, "uuid.lib")

static HRESULT configureDialog(IFileDialog *dialog, const CraFileDialog *config,
                               enum CraFileDialogMode mode) {
    FILEOPENDIALOGOPTIONS options;
    HRESULT result = IFileDialog_GetOptions(dialog, &options);
    if (FAILED(result)) return result;
    options |= FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST | FOS_NOCHANGEDIR | FOS_DONTADDTORECENT;
    if (mode == CraSaveFile) {
        options |= FOS_OVERWRITEPROMPT;
        if (config->patterns && *config->patterns) options |= FOS_STRICTFILETYPES;
    } else {
        options |= FOS_FILEMUSTEXIST;
        if (mode == CraOpenFolders) options |= FOS_PICKFOLDERS;
        if (config->multiple) options |= FOS_ALLOWMULTISELECT;
    }
    result = IFileDialog_SetOptions(dialog, options);
    if (FAILED(result)) return result;
    if (config->name && *config->name) {
        result = IFileDialog_SetFileName(dialog, (PCWSTR)config->name);
        if (FAILED(result)) return result;
    }
    if (config->title && *config->title) {
        result = IFileDialog_SetTitle(dialog, (PCWSTR)config->title);
        if (FAILED(result)) return result;
    }
    if (config->prompt && *config->prompt) {
        result = IFileDialog_SetOkButtonLabel(dialog, (PCWSTR)config->prompt);
        if (FAILED(result)) return result;
    }
    if (mode != CraOpenFolders && config->patterns && *config->patterns) {
        COMDLG_FILTERSPEC filter = {L"Supported file types", (PCWSTR)config->patterns};
        result = IFileDialog_SetFileTypes(dialog, 1, &filter);
        if (FAILED(result)) return result;
        if (mode == CraSaveFile && config->extension && *config->extension) {
            result = IFileDialog_SetDefaultExtension(dialog, (PCWSTR)config->extension);
            if (FAILED(result)) return result;
        }
    }
    IShellItem *folder = NULL;
    if (config->folder && *config->folder && SUCCEEDED(SHCreateItemFromParsingName(
            (PCWSTR)config->folder, NULL, &IID_IShellItem, (void **)&folder))) {
        // Each profile has its own remembered folder, independent of Shell history.
        IFileDialog_SetFolder(dialog, folder);
        IShellItem_Release(folder);
    }
    IFileDialogCustomize *customize = NULL;
    if (config->message && *config->message && SUCCEEDED(IFileDialog_QueryInterface(
            dialog, &IID_IFileDialogCustomize, (void **)&customize))) {
        IFileDialogCustomize_AddText(customize, 100, (PCWSTR)config->message);
        IFileDialogCustomize_Release(customize);
    }
    return S_OK;
}

static HRESULT reportPath(IShellItem *item, CraFileDialogPath report,
                          void *context, int directory) {
    PWSTR path = NULL;
    HRESULT result = IShellItem_GetDisplayName(item, SIGDN_FILESYSPATH, &path);
    if (SUCCEEDED(result) && path && *path) report(context, (const uint16_t *)path, directory);
    else if (SUCCEEDED(result)) result = E_FAIL;
    CoTaskMemFree(path);
    return result;
}

static HRESULT reportOpenResults(IFileOpenDialog *dialog, CraFileDialogPath report,
                                 void *context, int directory) {
    IShellItemArray *items = NULL;
    HRESULT result = IFileOpenDialog_GetResults(dialog, &items);
    if (FAILED(result)) return result;
    DWORD count = 0;
    result = IShellItemArray_GetCount(items, &count);
    for (DWORD i = 0; SUCCEEDED(result) && i < count; ++i) {
        IShellItem *item = NULL;
        result = IShellItemArray_GetItemAt(items, i, &item);
        if (SUCCEEDED(result)) {
            result = reportPath(item, report, context, directory);
            IShellItem_Release(item);
        }
    }
    IShellItemArray_Release(items);
    return result;
}

int craRunFileDialog(const CraFileDialog *config, CraFileDialogPath report, void *context) {
    HWND owner = (HWND)craSaveDialogOwner(config->owner);
    if (config->owner && !owner) return 0;
    enum CraFileDialogMode mode = config->mode;
    if (mode == CraOpenFilesOrFolders) {
        // Windows selects files and folders in distinct dialog modes.
        int answer = MessageBoxW(owner, L"Yes: choose a file.\nNo: choose a folder.",
                                 L"Choose a File or Folder", MB_YESNOCANCEL | MB_ICONQUESTION);
        if (answer != IDYES && answer != IDNO) return 0;
        mode = answer == IDYES ? CraOpenFiles : CraOpenFolders;
    }

    HRESULT result = CoInitializeEx(NULL, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    if (FAILED(result)) return 0;
    IFileDialog *dialog = NULL;
    BOOL saving = mode == CraSaveFile;
    result = CoCreateInstance(saving ? &CLSID_FileSaveDialog : &CLSID_FileOpenDialog,
                              NULL, CLSCTX_INPROC_SERVER, saving ? &IID_IFileSaveDialog : &IID_IFileOpenDialog,
                              (void **)&dialog);
    if (SUCCEEDED(result)) {
        result = configureDialog(dialog, config, mode);
        if (SUCCEEDED(result)) result = IFileDialog_Show(dialog, owner);
        if (SUCCEEDED(result) && saving) {
            IShellItem *item = NULL;
            result = IFileDialog_GetResult(dialog, &item);
            if (SUCCEEDED(result)) {
                result = reportPath(item, report, context, 0);
                IShellItem_Release(item);
            }
        } else if (SUCCEEDED(result)) {
            result = reportOpenResults((IFileOpenDialog *)dialog, report, context, mode == CraOpenFolders);
        }
        IFileDialog_Release(dialog);
    }
    CoUninitialize();
    return SUCCEEDED(result);
}
