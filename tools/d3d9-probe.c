/* Creates a Direct3D 9 device on a small window and prints whether a hardware (HAL) device was
 * created, with which vertex processing, and whether Wine's own Direct3D (wined3d.dll) did the
 * work. Checks that DirectX 9 games have a working path on an engine.
 *
 *     d3d9-probe.exe   ->   "d3d9 hal hardware wined3d yes hr 0", exit 0 when a device was created */
#define COBJMACROS
#include <windows.h>
#include <d3d9.h>
#include <stdio.h>

int main(void)
{
    WNDCLASSA wc = { 0 };
    wc.lpfnWndProc = DefWindowProcA;
    wc.hInstance = GetModuleHandleA(NULL);
    wc.lpszClassName = "d3d9probe";
    RegisterClassA(&wc);
    HWND window = CreateWindowA("d3d9probe", "d3d9 probe", WS_OVERLAPPEDWINDOW, 0, 0, 320, 240,
                                NULL, NULL, wc.hInstance, NULL);

    IDirect3D9 *d3d = Direct3DCreate9(D3D_SDK_VERSION);
    if (!d3d) { printf("d3d9 none\n"); return 1; }

    D3DPRESENT_PARAMETERS params = { 0 };
    params.Windowed = TRUE;
    params.SwapEffect = D3DSWAPEFFECT_DISCARD;
    params.BackBufferFormat = D3DFMT_UNKNOWN;
    params.hDeviceWindow = window;

    IDirect3DDevice9 *device = NULL;
    const char *processing = "hardware";
    HRESULT hr = IDirect3D9_CreateDevice(d3d, D3DADAPTER_DEFAULT, D3DDEVTYPE_HAL, window,
                                         D3DCREATE_HARDWARE_VERTEXPROCESSING, &params, &device);
    if (FAILED(hr))
    {
        processing = "software";
        hr = IDirect3D9_CreateDevice(d3d, D3DADAPTER_DEFAULT, D3DDEVTYPE_HAL, window,
                                     D3DCREATE_SOFTWARE_VERTEXPROCESSING, &params, &device);
    }
    printf("d3d9 %s %s wined3d %s hr %#lx\n", device ? "hal" : "none", device ? processing : "-",
           GetModuleHandleA("wined3d.dll") ? "yes" : "no", hr);
    if (device) IDirect3DDevice9_Release(device);
    IDirect3D9_Release(d3d);
    DestroyWindow(window);
    return device ? 0 : 1;
}
