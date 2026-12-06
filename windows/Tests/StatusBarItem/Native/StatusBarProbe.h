#pragma once

#ifdef __cplusplus
extern "C" {
#endif
typedef struct {
    int iconOnPrimary;
    int popupVisible;
    int menuItems;
    int sentInput;
} CraStatusBarReceipt;

void *testStatusBarOwner(void);
int testStatusBarRegistered(void *handle);
int testStatusBarExplorerRestart(void *handle);
int testStatusBarBegin(void *handle, int cancel);
int testStatusBarFinished(void);
CraStatusBarReceipt testStatusBarEnd(void *handle);
#ifdef __cplusplus
}
#endif
