"""GUINEO PLAYER: az RTX Video SDK bekötése az mpv vf_d3d11vpp szűrőjébe
(scaling-mode=rtx-sdk), valamint a név, az ikon és a kezdőképernyő cseréje.

Használat: python patch_mpv.py <mpv forrásmappa>
Minden horgonynak pontosan egyszer kell szerepelnie, különben leáll és nem ír.
"""
import pathlib
import sys

root = pathlib.Path(sys.argv[1])
path = root / "video/filter/vf_d3d11vpp.c"
src = path.read_text(encoding="utf-8")
if "rtx-sdk" in src:
    sys.exit("Már módosítva van.")


def rep(old, new):
    global src
    if src.count(old) != 1:
        sys.exit(f"Horgony {src.count(old)}x szerepel:\n{old}")
    src = src.replace(old, new)


rep("    SCALING_NVIDIA_RTX,\n};", "    SCALING_NVIDIA_RTX,\n    SCALING_RTX_SDK,\n};")
rep("    bool nvidia_true_hdr;\n};", "    bool nvidia_true_hdr;\n    int rtx_quality;\n};")
rep("    UINT output_seq;\n};", """    UINT output_seq;

    // RTX Video SDK, through rtx_bridge.dll next to the executable.
    HMODULE rtx_dll;
    void *rtx;
    int (*rtx_state)(void *h, unsigned *err);
    bool rtx_on;     // false: HDR or scale<=1, frames pass through untouched
    bool rtx_ready;  // the SDK has finished its slow background startup
    bool rtx_failed; // fall back to the driver's own upscaler
    unsigned (*rtx_upscale)(void *h, ID3D11Texture2D *in, ID3D11Texture2D *out,
                            unsigned w, unsigned h_, unsigned ow, unsigned oh,
                            int quality);
    ID3D11Texture2D *rtx_in; // source-sized RGB input of the upscaler
};""")

# Az mpv a képet lefelé, a vágási keretet felfelé kerekítheti; a keret ne lógjon ki a képből.
rep("""        p->out_params.crop.y1 = lrintf(p->opts->scale * p->out_params.crop.y1);
""", """        p->out_params.crop.y1 = lrintf(p->opts->scale * p->out_params.crop.y1);
        p->out_params.crop.x1 = MPMIN(p->out_params.crop.x1, p->out_params.w);
        p->out_params.crop.y1 = MPMIN(p->out_params.crop.y1, p->out_params.h);
""")

# A videóprocesszor SDK módban csak RGB-re alakít, a forrás méretében.
rep("""        .OutputWidth = p->out_params.w,
        .OutputHeight = p->out_params.h,
    };""", """        .OutputWidth = p->rtx_ready ? p->params.w : p->out_params.w,
        .OutputHeight = p->rtx_ready ? p->params.h : p->out_params.h,
    };""")

rep("""static struct mp_image *render(struct mp_filter *vf)
{""", """static bool init_rtx_sdk(struct mp_filter *vf)
{
    struct priv *p = vf->priv;

    p->rtx_dll = LoadLibraryExW(L"rtx_bridge.dll", NULL,
                                LOAD_LIBRARY_SEARCH_APPLICATION_DIR |
                                LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!p->rtx_dll) {
        MP_ERR(vf, "Could not load rtx_bridge.dll.\\n");
        return false;
    }
    void *(*open)(ID3D11Device *dev) =
        (void *)GetProcAddress(p->rtx_dll, "rtxb_open");
    p->rtx_state = (void *)GetProcAddress(p->rtx_dll, "rtxb_state");
    p->rtx_upscale = (void *)GetProcAddress(p->rtx_dll, "rtxb_upscale");
    if (!open || !p->rtx_state || !p->rtx_upscale)
        return false;
    p->rtx = open(p->vo_dev);
    return !!p->rtx;
}

// Startup takes seconds; until then frames go through the plain scaler, in the
// same output format, so that playback is never held up.
static void poll_rtx_sdk(struct mp_filter *vf)
{
    struct priv *p = vf->priv;
    if (!p->rtx || p->rtx_ready || p->rtx_failed)
        return;
    unsigned err = 0;
    int state = p->rtx_state(p->rtx, &err);
    if (state == 0)
        return;
    p->rtx_ready = state == 1;
    p->rtx_failed = !p->rtx_ready;
    if (p->rtx_ready) {
        MP_VERBOSE(vf, "RTX Video SDK active, quality %d.\\n", p->opts->rtx_quality);
    } else {
        MP_WARN(vf, "RTX Video SDK init failed (%#x), using the driver's upscaler.\\n", err);
    }
    destroy_video_proc(vf);
}
static bool alloc_rtx_input(struct mp_filter *vf)
{
    struct priv *p = vf->priv;
    if (p->rtx_in)
        return true;
    D3D11_TEXTURE2D_DESC desc = {
        .Width = p->params.w,
        .Height = p->params.h,
        .MipLevels = 1,
        .ArraySize = 1,
        .Format = DXGI_FORMAT_R10G10B10A2_UNORM,
        .SampleDesc.Count = 1,
        .BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE,
    };
    HRESULT hr = ID3D11Device_CreateTexture2D(p->vo_dev, &desc, NULL, &p->rtx_in);
    if (FAILED(hr))
        MP_ERR(vf, "Could not create RTX input: %s\\n", mp_HRESULT_to_str(hr));
    return SUCCEEDED(hr);
}

static struct mp_image *render(struct mp_filter *vf)
{""")
rep("""    in = mp_refqueue_get(p->queue, 0);
    if (!in)
        goto cleanup;
""", """    poll_rtx_sdk(vf);

    in = mp_refqueue_get(p->queue, 0);
    if (!in)
        goto cleanup;
""")
rep("""        enable_nvidia_rtx_extension(vf);
        break;
    }
""", """        enable_nvidia_rtx_extension(vf);
        break;
    case SCALING_RTX_SDK:
        if (p->rtx_failed)
            enable_nvidia_rtx_extension(vf);
        break;
    }
""")

rep("""    ID3D11Texture2D *d3d_out_tex = (void *)out->planes[0];
""", """    ID3D11Texture2D *d3d_out_tex = (void *)out->planes[0];
    if (p->rtx_ready && !alloc_rtx_input(vf))
        goto cleanup;
    ID3D11Texture2D *vpp_out_tex = p->rtx_ready ? p->rtx_in : d3d_out_tex;
""")
rep("(ID3D11Resource *)d3d_out_tex,", "(ID3D11Resource *)vpp_out_tex,")
rep("""        MP_ERR(vf, "VideoProcessorBlt failed.\\n");
        goto cleanup;
    }
""", """        MP_ERR(vf, "VideoProcessorBlt failed.\\n");
        goto cleanup;
    }

    if (p->rtx_ready) {
        unsigned err = p->rtx_upscale(p->rtx, p->rtx_in, d3d_out_tex,
                                      p->params.w, p->params.h,
                                      p->out_params.w, p->out_params.h,
                                      p->opts->rtx_quality);
        if (err) {
            MP_WARN(vf, "RTX Video SDK upscaling failed (%#x), using the driver's upscaler.\\n", err);
            p->rtx_ready = false;
            p->rtx_failed = retry = true;
            goto cleanup;
        }
    }
""")

# Futás közbeni SDK-hiba: ugyanazt a kockát a driver skálázója rajzolja újra.
rep("""    struct mp_image *in = NULL, *out = NULL;
""", """    struct mp_image *in = NULL, *out = NULL;
    bool retry = false;
""")
rep("""        TA_FREEP(&out);
    return out;
""", """        TA_FREEP(&out);
    if (retry) {
        destroy_video_proc(vf);
        return render(vf);
    }
    return out;
""")

# A DXGI az alapszínekből következtet a mátrixra; ha a kettő eltér, a mátrix a mérvadó.
rep("""        DXGI_COLOR_SPACE_TYPE in = mp_params_to_dxgi_colorspace(vf->log, &p->params);
        DXGI_COLOR_SPACE_TYPE out = mp_params_to_dxgi_colorspace(vf->log, &p->out_params);
""", """        struct mp_image_params in_csp = p->params, out_csp = p->out_params;
        if (p->rtx_on && p->params.repr.sys == PL_COLOR_SYSTEM_BT_601) {
            in_csp.color.primaries = PL_COLOR_PRIM_BT_601_525;
            out_csp.color.primaries = PL_COLOR_PRIM_BT_709;
        } else if (p->rtx_on && p->params.repr.sys == PL_COLOR_SYSTEM_BT_709) {
            in_csp.color.primaries = out_csp.color.primaries = PL_COLOR_PRIM_BT_709;
        }
        DXGI_COLOR_SPACE_TYPE in = mp_params_to_dxgi_colorspace(vf->log, &in_csp);
        DXGI_COLOR_SPACE_TYPE out = mp_params_to_dxgi_colorspace(vf->log, &out_csp);
""")

rep("""        destroy_video_proc(vf);

        p->params = in_fmt->params;
        p->out_params = p->params;
""", """        destroy_video_proc(vf);
        SAFE_RELEASE(p->rtx_in);

        p->params = in_fmt->params;
        p->out_params = p->params;
""")
rep("""            p->out_params.hw_subfmt = p->opts->format;

""", """            p->out_params.hw_subfmt = p->opts->format;

        p->rtx_on = false;
        if (p->rtx) {
            mp_image_params_guess_csp(&p->params);
            p->rtx_on = p->opts->scale > 1 &&
                        !pl_color_space_is_hdr(&p->params.color);
            if (!p->rtx_on)
                p->out_params = p->params;
        }
        if (p->rtx_on) {
            // Match the window to the pixel, but keep even sizes: the D3D11
            // frame pool cannot hold odd ones.
            p->out_params.w = MP_ALIGN_UP((int)lrintf(p->opts->scale * p->params.w), 2);
            p->out_params.h = MP_ALIGN_UP((int)lrintf(p->opts->scale * p->params.h), 2);
            p->out_params.crop.x1 = MPMIN(p->out_params.crop.x1, p->out_params.w);
            p->out_params.crop.y1 = MPMIN(p->out_params.crop.y1, p->out_params.h);
            // The SDK works on RGB; 10 bits avoid rounding losses for 8 bit video too.
            p->out_params.color = p->params.color;
            p->out_params.hw_subfmt = IMGFMT_X2BGR10;
            p->out_params.repr = (struct pl_color_repr){
                .sys = PL_COLOR_SYSTEM_RGB,
                .levels = PL_COLOR_LEVELS_FULL,
            };
            p->out_params.chroma_location = PL_CHROMA_UNKNOWN;
            // DXGI has no BT.601 RGB, the video processor converts to BT.709.
            if (p->params.repr.sys == PL_COLOR_SYSTEM_BT_601)
                p->out_params.color.primaries = PL_COLOR_PRIM_BT_709;
        }

""")
rep("""    destroy_video_proc(vf);

    flush_frames(vf);
""", """    destroy_video_proc(vf);
    SAFE_RELEASE(p->rtx_in);
    // The SDK instance stays alive on purpose, see rtx_bridge.cpp.

    flush_frames(vf);
""")
rep("""    mp_refqueue_add_in_format(p->queue, IMGFMT_D3D11, 0);
""", """    if (p->opts->scaling_mode == SCALING_RTX_SDK && !init_rtx_sdk(f))
        goto fail;

    mp_refqueue_add_in_format(p->queue, IMGFMT_D3D11, 0);
""")
rep("""        {"nvidia", SCALING_NVIDIA_RTX})},""", """        {"nvidia", SCALING_NVIDIA_RTX},
        {"rtx-sdk", SCALING_RTX_SDK})},
    {"rtx-quality", OPT_INT(rtx_quality), M_RANGE(1, 4)},""")
rep("            .field_parity = MP_FIELD_PARITY_AUTO,\n        },",
    "            .field_parity = MP_FIELD_PARITY_AUTO,\n            .rtx_quality = 4,\n        },")

changes = {path: src}

# Kilépés: az mpv ekkor már mindent elmentett és lezárt. Betöltött SDK mellett az
# NVIDIA nvapi modulja a DLL-ek leválasztásakor összeomlik, ezért ezt kihagyjuk.
path = root / "osdep/main-fn-win.c"
src = path.read_text(encoding="utf-8")
rep("""    talloc_free(argv_u8);
    return ret;
""", """    talloc_free(argv_u8);
    if (GetModuleHandleW(L"rtx_bridge.dll")) {
        fflush(NULL);
        TerminateProcess(GetCurrentProcess(), ret);
    }
    return ret;
""")
rep("#include <windows.h>\n", "#include <stdio.h>\n#include <windows.h>\n")
changes[path] = src

# Név: programleírás (tálca, feladatkezelő) és kezdőképernyő.
path = root / "osdep/mpv.rc"
src = path.read_text(encoding="utf-8")
rep('VALUE "FileDescription", "mpv"', 'VALUE "FileDescription", "GUINEO PLAYER"')
rep('VALUE "ProductName", "mpv"', 'VALUE "ProductName", "GUINEO PLAYER (mpv)"')
rep('VALUE "OriginalFilename", "mpv.exe"', 'VALUE "OriginalFilename", "GuineoPlayer.exe"')
changes[path] = src

path = root / "player/lua/osc.lua"
src = path.read_text(encoding="utf-8")
logo = (pathlib.Path(__file__).parent / "logo.ass").read_text(encoding="utf-8").splitlines()
a, b = src.index("local logo_lines = {"), src.index("local santa_hat_lines = {")
src = src[:a] + "local logo_lines = {\n" + "".join(f"    [[{line}]],\n" for line in logo) + "}\n\n" + src[b:]
# A logó 130 egység a 360 magas vásznon, a szöveggel együtt középre igazítva.
rep("(display_w - 1800 / 32) / 2, (display_h - 1800 / 32) / 2",
    "(display_w - 130) / 2, (display_h - 130 - 50) / 2")
rep("is_december and not user_opts.greenandgrumpy", "false")  # a sapka az mpv ikonjára való
rep("icon_y + 65", "icon_y + 130 + 12")
# A felirat szövegét a scripts/panel.lua adja, a beállított nyelven.
rep('"Drop files or URLs to play here."',
    '"{\\\\b1}VIDEO PLAYER{\\\\b0}\\\\N{\\\\fs14}" .. (state.start_text or "")')
rep('observe_cached("idle-active", request_tick)', '''observe_cached("idle-active", request_tick)
mp.observe_property("user-data/nyito-felirat", "native", function(_, v)
    state.start_text = v
    request_tick()
end)''')
changes[path] = src

# Csak akkor írunk, ha minden horgony megvolt.
for path, text in changes.items():
    path.write_text(text, encoding="utf-8", newline="\n")
    print("OK:", path)

# Programikon (ablak, tálca, fájl).
icon = pathlib.Path(__file__).parent / "icon.ico"
(root / "etc/mpv-icon.ico").write_bytes(icon.read_bytes())
print("OK:", root / "etc/mpv-icon.ico")
