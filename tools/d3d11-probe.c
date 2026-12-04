/* Creates a Direct3D 11 device and prints the feature level it got, and whether Wine's own
 * Direct3D (wined3d.dll) did the work. Release gate: DXMT, found through WINEDLLPATH_FIRST, has
 * to load in place of Wine's d3d11 and reach feature level 11_0.
 *
 *     d3d11-probe.exe   ->   "level 0xb100 wined3d no", exit 0 when a device was created */
#define COBJMACROS
#include <windows.h>
#include <d3d11.h>
#include <stdio.h>

int main(void)
{
    static const D3D_FEATURE_LEVEL levels[] = {
        D3D_FEATURE_LEVEL_11_1, D3D_FEATURE_LEVEL_11_0, D3D_FEATURE_LEVEL_10_1,
        D3D_FEATURE_LEVEL_10_0, D3D_FEATURE_LEVEL_9_3,
    };
    ID3D11Device *device = NULL;
    D3D_FEATURE_LEVEL level = 0;
    HRESULT hr = D3D11CreateDevice(NULL, D3D_DRIVER_TYPE_HARDWARE, NULL, 0, levels,
                                   ARRAYSIZE(levels), D3D11_SDK_VERSION, &device, &level, NULL);
    printf("level %#x wined3d %s hr %#lx\n", level, GetModuleHandleA("wined3d.dll") ? "yes" : "no", hr);
    if (device) ID3D11Device_Release(device);
    return SUCCEEDED(hr) ? 0 : 1;
}
