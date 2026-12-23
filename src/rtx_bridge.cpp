// This software contains source code provided by NVIDIA Corporation.
//
// rtx_bridge.dll: vékony C felület az RTX Video SDK felskálázójához (VSR, D3D11).
// Az mpv MinGW-vel fordul, az SDK könyvtára MSVC-s, ezért kell külön DLL.
#include <windows.h>
#include <d3d11_4.h>
#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <mutex>
#include <thread>

#include <nvsdk_ngx_defs.h>
#include <nvsdk_ngx_defs_vsr.h>
#include <nvsdk_ngx_helpers_vsr.h>

#pragma comment(lib, "nvsdk_ngx_s.lib")
#pragma comment(lib, "d3d11")
#pragma comment(lib, "user32")
#pragma comment(lib, "shell32")
#pragma comment(lib, "advapi32")

template <class T> static void release(T*& p) { if (p) { p->Release(); p = nullptr; } }

namespace {

// Az NGX indítása több másodperc, ezért háttérszálon fut, és a példány a
// program végéig él: a szűrő átméretezéskor és fájlváltáskor is újra létrejön.
enum State { PENDING = 0, READY = 1, FAILED = 2 };
struct Bridge {
    std::atomic<int> status{PENDING};
    unsigned err = 0;
    ID3D11Device* dev = nullptr;
    ID3D11DeviceContext1* ctx = nullptr;
    ID3D11Multithread* mt = nullptr;
    ID3DDeviceContextState* state = nullptr;
    ID3D11Texture2D* out = nullptr;
    D3D11_TEXTURE2D_DESC outDesc = {};
    NVSDK_NGX_Parameter* params = nullptr;
    NVSDK_NGX_Handle* vsr = nullptr;
    bool ngx = false;
};

std::mutex g_lock;
Bridge* g_bridge = nullptr;

// Kizárólagos hozzáférés a közös kontextushoz, saját állapottal. Kilépéskor
// a megjelenítő szál által beállított állapot változatlanul visszakerül.
struct Exclusive {
    Bridge* b;
    ID3DDeviceContextState* prev = nullptr;
    explicit Exclusive(Bridge* br) : b(br) {
        b->mt->Enter();
        b->ctx->SwapDeviceContextState(b->state, &prev);
    }
    ~Exclusive() {
        b->ctx->SwapDeviceContextState(prev, nullptr);
        release(prev);
        b->mt->Leave();
    }
};

void destroy(Bridge* b)
{
    if (b->vsr) { Exclusive e(b); NVSDK_NGX_D3D11_ReleaseFeature(b->vsr); }
    if (b->params) NVSDK_NGX_D3D11_DestroyParameters(b->params);
    if (b->ngx) NVSDK_NGX_D3D11_Shutdown1(b->dev);
    release(b->out);
    release(b->state);
    release(b->mt);
    release(b->ctx);
    release(b->dev);
    delete b;
}

unsigned init(Bridge* b, ID3D11Device* dev)
{
    ID3D11Device1* dev1 = nullptr;
    ID3D11DeviceContext* c = nullptr;
    dev->GetImmediateContext(&c);
    HRESULT hr = c->QueryInterface(IID_PPV_ARGS(&b->ctx));
    if (SUCCEEDED(hr)) hr = c->QueryInterface(IID_PPV_ARGS(&b->mt));
    if (SUCCEEDED(hr)) hr = dev->QueryInterface(IID_PPV_ARGS(&dev1));
    if (SUCCEEDED(hr)) {
        D3D_FEATURE_LEVEL fl = dev->GetFeatureLevel();
        hr = dev1->CreateDeviceContextState(0, &fl, 1, D3D11_SDK_VERSION,
                                            __uuidof(ID3D11Device1), nullptr, &b->state);
    }
    release(dev1);
    release(c);
    if (FAILED(hr)) return (unsigned)hr;
    b->mt->SetMultithreadProtected(TRUE);

    // Az nvngx_vsr.dll e DLL mellett van; az NGX a naplóit a temp mappába írja.
    static wchar_t dir[MAX_PATH], tmp[MAX_PATH];
    HMODULE self = nullptr;
    GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT,
                       (LPCWSTR)&g_bridge, &self);
    GetModuleFileNameW(self, dir, MAX_PATH);
    if (wchar_t* s = wcsrchr(dir, L'\\')) *s = 0;
    GetTempPathW(MAX_PATH, tmp);
    const wchar_t* paths[] = { dir };
    NVSDK_NGX_FeatureCommonInfo info = {};
    info.PathListInfo.Path = paths;
    info.PathListInfo.Length = 1;

    // RTXB_TRACE=1: az indítás lépéseinek ideje a hibakimenetre.
    bool trace = getenv("RTXB_TRACE") != nullptr;
    ULONGLONG t0 = GetTickCount64();
    NVSDK_NGX_Result r = NVSDK_NGX_D3D11_Init(0, tmp, dev, &info);
    if (trace) fprintf(stderr, "rtxb init %llu ms\n", GetTickCount64() - t0);
    if (NVSDK_NGX_FAILED(r)) return r;
    b->ngx = true;
    r = NVSDK_NGX_D3D11_GetCapabilityParameters(&b->params);
    if (NVSDK_NGX_FAILED(r)) return r;
    int avail = 0;
    b->params->Get(NVSDK_NGX_Parameter_VSR_Available, &avail);
    if (!avail) return NVSDK_NGX_Result_FAIL_FeatureNotSupported;
    if (trace) fprintf(stderr, "rtxb caps %llu ms\n", GetTickCount64() - t0);
    NVSDK_NGX_Feature_Create_Params cp = {};
    // A közös kontextust csak a tényleges létrehozás idejére foglaljuk le.
    Exclusive e(b);
    r = NGX_D3D11_CREATE_VSR_EXT(b->ctx, &b->vsr, b->params, &cp);
    if (trace) fprintf(stderr, "rtxb create %llu ms\n", GetTickCount64() - t0);
    return NVSDK_NGX_FAILED(r) ? r : 0;
}

} // namespace

// Azonnal visszatér; az indítás a háttérben megy, állapota: rtxb_state().
extern "C" __declspec(dllexport) void* rtxb_open(ID3D11Device* dev)
{
    std::lock_guard<std::mutex> l(g_lock);
    if (g_bridge && g_bridge->dev == dev) return g_bridge;
    if (g_bridge) {
        // Új videókimenet, új eszköz. Futó indítást nem lehet megszakítani.
        if (g_bridge->status == PENDING) return nullptr;
        destroy(g_bridge);
        g_bridge = nullptr;
    }
    Bridge* b = new Bridge;
    b->dev = dev;
    dev->AddRef();
    g_bridge = b;
    std::thread([b] {
        b->err = init(b, b->dev);
        b->status = b->err ? FAILED : READY;
    }).detach();
    return b;
}

extern "C" __declspec(dllexport) int rtxb_state(void* h, unsigned* err)
{
    std::lock_guard<std::mutex> l(g_lock);
    if (!h || h != g_bridge) { *err = 1; return FAILED; }
    int s = g_bridge->status;
    *err = s == FAILED ? g_bridge->err : 0;
    return s;
}
// in: RGB textúra w*h; dst: RGB textúra ow*oh. Siker: 0, különben NGX/HRESULT kód.
extern "C" __declspec(dllexport) unsigned rtxb_upscale(void* h, ID3D11Texture2D* in, ID3D11Texture2D* dst,
                                                       unsigned w, unsigned hgt, unsigned ow, unsigned oh, int quality)
{
    std::lock_guard<std::mutex> l(g_lock);
    Bridge* b = (Bridge*)h;
    if (!b || b != g_bridge || b->status != READY) return 1;

    // Az NGX írható (UAV) célt kér, az mpv képkockái nem azok, ezért köztes textúrába ír.
    D3D11_TEXTURE2D_DESC d;
    dst->GetDesc(&d);
    if (!b->out || b->outDesc.Width != ow || b->outDesc.Height != oh || b->outDesc.Format != d.Format) {
        release(b->out);
        D3D11_TEXTURE2D_DESC t = {};
        t.Width = ow; t.Height = oh; t.Format = d.Format;
        t.MipLevels = t.ArraySize = t.SampleDesc.Count = 1;
        t.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE | D3D11_BIND_UNORDERED_ACCESS;
        HRESULT hr = b->dev->CreateTexture2D(&t, nullptr, &b->out);
        if (FAILED(hr)) return (unsigned)hr;
        b->outDesc = t;
    }

    NVSDK_NGX_D3D11_VSR_Eval_Params p = {};
    p.pInput = in;
    p.pOutput = b->out;
    p.InputSubrectSize = { w, hgt };
    p.OutputSubrectSize = { ow, oh };
    p.QualityLevel = (NVSDK_NGX_VSR_QualityLevel)quality;

    Exclusive e(b);
    NVSDK_NGX_Result r = NGX_D3D11_EVALUATE_VSR_EXT(b->ctx, b->vsr, b->params, &p);
    if (NVSDK_NGX_FAILED(r)) return r;
    b->ctx->CopySubresourceRegion(dst, 0, 0, 0, 0, b->out, 0, nullptr);
    return 0;
}
