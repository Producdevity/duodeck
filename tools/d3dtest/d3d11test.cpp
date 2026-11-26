// Direct3D 11 load test: 600 alpha-blended textured quads from a dynamic vertex buffer, 4096 depth-tested
// triangles, 8 translucent full-screen layers. Shaders are compiled at start-up with Wine's d3dcompiler_47.
// Usage: d3d11test.exe [seconds] [output prefix]
#include <d3d11.h>
#include <dxgi.h>
#include <d3dcompiler.h>
#include "common.h"

static const char *hlsl =
    "cbuffer C : register(b0) { float4 r0; float4 r1; float4 r2; float4 r3; };\n"
    "struct VI { float3 p : POSITION; float4 c : COLOR0; float2 uv : TEXCOORD0; };\n"
    "struct VO { float4 p : SV_Position; float4 c : COLOR0; float2 uv : TEXCOORD0; };\n"
    "VO vs(VI i) { VO o; o.p = i.p.x * r0 + i.p.y * r1 + i.p.z * r2 + r3; o.c = i.c; o.uv = i.uv; return o; }\n"
    "Texture2D tex : register(t0);\nSamplerState smp : register(s0);\n"
    "float4 ps_tex(VO i) : SV_Target { return tex.Sample(smp, i.uv) * i.c; }\n"
    "float4 ps_flat(VO i) : SV_Target { return i.c; }\n";

static ID3D11Device *dev;
static ID3D11DeviceContext *ctx;
static ID3D11Buffer *qvb, *mvb, *mib, *cb;
static ID3D11VertexShader *vs;
static ID3D11PixelShader *ps_tex, *ps_flat;
static ID3D11InputLayout *layout;
static ID3D11ShaderResourceView *srv;
static ID3D11SamplerState *smp;
static ID3D11BlendState *blend_on, *blend_off;
static ID3D11DepthStencilState *z_on, *z_off;
static ID3D11RasterizerState *rs;

static ID3DBlob *compile(pD3DCompile fn, const char *entry, const char *target) {
  ID3DBlob *code = NULL, *err = NULL;
  HRESULT hr = fn(hlsl, strlen(hlsl), "d3d11test", NULL, NULL, entry, target, 0, 0, &code, &err);
  if (FAILED(hr)) {
    lg("D3DCompile(%s,%s): hr=0x%08lx %s", entry, target, (unsigned long)hr, err ? (const char *)err->GetBufferPointer() : "");
    fail("D3DCompile", hr);
  }
  return code;
}

static void set_matrix(const Mat &m) { ctx->UpdateSubresource(cb, 0, NULL, m.m, 0, 0); }

static void scene(float t, ID3D11RenderTargetView *rtv, ID3D11DepthStencilView *dsv) {
  static const float clear[4] = {0x10 / 255.0f, 0x18 / 255.0f, 0x30 / 255.0f, 1};
  D3D11_VIEWPORT vp = {0, 0, W, H, 0, 1};
  ctx->OMSetRenderTargets(1, &rtv, dsv);
  ctx->RSSetViewports(1, &vp);
  ctx->RSSetState(rs);
  ctx->ClearRenderTargetView(rtv, clear);
  ctx->ClearDepthStencilView(dsv, D3D11_CLEAR_DEPTH, 1.0f, 0);
  ctx->IASetInputLayout(layout);
  ctx->IASetPrimitiveTopology(D3D11_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
  ctx->VSSetShader(vs, NULL, 0);
  ctx->VSSetConstantBuffers(0, 1, &cb);
  ctx->PSSetSamplers(0, 1, &smp);
  UINT stride = sizeof(Vtx), off = 0;

  set_matrix(mat_mul(mesh_world(t), mesh_proj()));
  ctx->PSSetShader(ps_flat, NULL, 0);
  ctx->OMSetBlendState(blend_off, NULL, 0xffffffff);
  ctx->OMSetDepthStencilState(z_on, 0);
  ctx->IASetVertexBuffers(0, 1, &mvb, &stride, &off);
  ctx->IASetIndexBuffer(mib, DXGI_FORMAT_R16_UINT, 0);
  ctx->DrawIndexed(MESH_IDX, 0, 0);

  static Vtx q[MAXQV];
  int n = build_quads(q, t);
  D3D11_MAPPED_SUBRESOURCE m;
  ctx->Map(qvb, 0, D3D11_MAP_WRITE_DISCARD, 0, &m);
  memcpy(m.pData, q, n * sizeof(Vtx));
  ctx->Unmap(qvb, 0);
  set_matrix(mat_ortho_px());
  ctx->PSSetShader(ps_tex, NULL, 0);
  ctx->PSSetShaderResources(0, 1, &srv);
  ctx->OMSetBlendState(blend_on, NULL, 0xffffffff);
  ctx->OMSetDepthStencilState(z_off, 0);
  ctx->IASetVertexBuffers(0, 1, &qvb, &stride, &off);
  ctx->Draw(n, 0);
}

static ID3D11Buffer *make_buffer(UINT size, UINT bind, D3D11_USAGE usage, const void *data) {
  D3D11_BUFFER_DESC d = {};
  d.ByteWidth = size; d.BindFlags = bind; d.Usage = usage;
  d.CPUAccessFlags = usage == D3D11_USAGE_DYNAMIC ? D3D11_CPU_ACCESS_WRITE : 0;
  D3D11_SUBRESOURCE_DATA sd = {data, 0, 0};
  ID3D11Buffer *b = NULL;
  HRESULT hr = dev->CreateBuffer(&d, data ? &sd : NULL, &b);
  if (FAILED(hr)) fail("CreateBuffer", hr);
  return b;
}

static ID3D11Texture2D *make_tex(DXGI_FORMAT f, UINT bind, D3D11_USAGE usage, UINT cpu, const void *data) {
  D3D11_TEXTURE2D_DESC d = {};
  d.Width = data ? TEXSZ : W; d.Height = data ? TEXSZ : H; d.MipLevels = 1; d.ArraySize = 1; d.Format = f;
  d.SampleDesc.Count = 1; d.Usage = usage; d.BindFlags = bind; d.CPUAccessFlags = cpu;
  D3D11_SUBRESOURCE_DATA sd = {data, TEXSZ * 4, 0};
  ID3D11Texture2D *t = NULL;
  HRESULT hr = dev->CreateTexture2D(&d, data ? &sd : NULL, &t);
  if (FAILED(hr)) fail("CreateTexture2D", hr);
  return t;
}

int main(int argc, char **argv) {
  double seconds = argc > 1 ? atof(argv[1]) : 10;
  init_log("d3d11", argc > 2 ? argv[2] : "d3d11test");
  HWND hwnd = make_window("d3d11test");

  IDXGIFactory *fac = NULL;
  HRESULT hr = CreateDXGIFactory(__uuidof(IDXGIFactory), (void **)&fac);
  if (FAILED(hr)) fail("CreateDXGIFactory", hr);
  IDXGIAdapter *ad = NULL;
  hr = fac->EnumAdapters(0, &ad);
  if (FAILED(hr)) fail("EnumAdapters", hr);
  DXGI_ADAPTER_DESC add = {};
  ad->GetDesc(&add);
  char name[256];
  WideCharToMultiByte(CP_UTF8, 0, add.Description, -1, name, sizeof name, NULL, NULL);
  lg("adapter: %s | vendor 0x%04x device 0x%04x | dedicated %llu MB shared %llu MB", name, add.VendorId, add.DeviceId,
     (unsigned long long)add.DedicatedVideoMemory >> 20, (unsigned long long)add.SharedSystemMemory >> 20);

  DXGI_SWAP_CHAIN_DESC sc = {};
  sc.BufferDesc.Width = W; sc.BufferDesc.Height = H; sc.BufferDesc.Format = DXGI_FORMAT_B8G8R8A8_UNORM;
  sc.SampleDesc.Count = 1; sc.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT; sc.BufferCount = 1;
  sc.OutputWindow = hwnd; sc.Windowed = TRUE; sc.SwapEffect = DXGI_SWAP_EFFECT_DISCARD;
  static const D3D_FEATURE_LEVEL levels[] = {D3D_FEATURE_LEVEL_11_0, D3D_FEATURE_LEVEL_10_1, D3D_FEATURE_LEVEL_10_0,
                                             D3D_FEATURE_LEVEL_9_3, D3D_FEATURE_LEVEL_9_2, D3D_FEATURE_LEVEL_9_1};
  IDXGISwapChain *swap = NULL;
  D3D_FEATURE_LEVEL got = (D3D_FEATURE_LEVEL)0;
  hr = D3D11CreateDeviceAndSwapChain(ad, D3D_DRIVER_TYPE_UNKNOWN, NULL, 0, levels, 6, D3D11_SDK_VERSION, &sc, &swap, &dev, &got, &ctx);
  lg("D3D11CreateDeviceAndSwapChain: hr=0x%08lx feature_level=0x%04x", (unsigned long)hr, (unsigned)got);
  if (FAILED(hr)) fail("D3D11CreateDeviceAndSwapChain", hr);
  report_module("d3d11.dll");
  report_module("dxgi.dll");
  report_module("wined3d.dll");

  HMODULE comp = LoadLibraryA("d3dcompiler_47.dll");
  pD3DCompile compile_fn = comp ? (pD3DCompile)GetProcAddress(comp, "D3DCompile") : NULL;
  if (!compile_fn) fail("load d3dcompiler_47.dll", GetLastError());
  const char *vt = got >= D3D_FEATURE_LEVEL_10_0 ? "vs_4_0" : "vs_4_0_level_9_1";
  const char *pt = got >= D3D_FEATURE_LEVEL_10_0 ? "ps_4_0" : "ps_4_0_level_9_1";
  ID3DBlob *vsb = compile(compile_fn, "vs", vt), *p1 = compile(compile_fn, "ps_tex", pt), *p2 = compile(compile_fn, "ps_flat", pt);
  if (FAILED(hr = dev->CreateVertexShader(vsb->GetBufferPointer(), vsb->GetBufferSize(), NULL, &vs))) fail("CreateVertexShader", hr);
  if (FAILED(hr = dev->CreatePixelShader(p1->GetBufferPointer(), p1->GetBufferSize(), NULL, &ps_tex))) fail("CreatePixelShader", hr);
  if (FAILED(hr = dev->CreatePixelShader(p2->GetBufferPointer(), p2->GetBufferSize(), NULL, &ps_flat))) fail("CreatePixelShader", hr);
  D3D11_INPUT_ELEMENT_DESC il[] = {
      {"POSITION", 0, DXGI_FORMAT_R32G32B32_FLOAT, 0, 0, D3D11_INPUT_PER_VERTEX_DATA, 0},
      {"COLOR", 0, DXGI_FORMAT_B8G8R8A8_UNORM, 0, 12, D3D11_INPUT_PER_VERTEX_DATA, 0},
      {"TEXCOORD", 0, DXGI_FORMAT_R32G32_FLOAT, 0, 16, D3D11_INPUT_PER_VERTEX_DATA, 0}};
  if (FAILED(hr = dev->CreateInputLayout(il, 3, vsb->GetBufferPointer(), vsb->GetBufferSize(), &layout))) fail("CreateInputLayout", hr);

  Vtx *mv = (Vtx *)malloc(sizeof(Vtx) * MESH_VERTS);
  uint16_t *mi = (uint16_t *)malloc(sizeof(uint16_t) * MESH_IDX);
  build_mesh(mv, mi);
  mvb = make_buffer(MESH_VERTS * sizeof(Vtx), D3D11_BIND_VERTEX_BUFFER, D3D11_USAGE_IMMUTABLE, mv);
  mib = make_buffer(MESH_IDX * 2, D3D11_BIND_INDEX_BUFFER, D3D11_USAGE_IMMUTABLE, mi);
  qvb = make_buffer(MAXQV * sizeof(Vtx), D3D11_BIND_VERTEX_BUFFER, D3D11_USAGE_DYNAMIC, NULL);
  cb = make_buffer(64, D3D11_BIND_CONSTANT_BUFFER, D3D11_USAGE_DEFAULT, NULL);

  static uint32_t px[TEXSZ * TEXSZ];
  build_texture(px);
  ID3D11Texture2D *tx = make_tex(DXGI_FORMAT_B8G8R8A8_UNORM, D3D11_BIND_SHADER_RESOURCE, D3D11_USAGE_IMMUTABLE, 0, px);
  if (FAILED(hr = dev->CreateShaderResourceView(tx, NULL, &srv))) fail("CreateShaderResourceView", hr);

  D3D11_SAMPLER_DESC sd = {};
  sd.Filter = D3D11_FILTER_MIN_MAG_MIP_LINEAR; sd.AddressU = sd.AddressV = sd.AddressW = D3D11_TEXTURE_ADDRESS_CLAMP;
  sd.ComparisonFunc = D3D11_COMPARISON_NEVER; sd.MaxLOD = D3D11_FLOAT32_MAX;
  dev->CreateSamplerState(&sd, &smp);
  D3D11_BLEND_DESC bd = {};
  bd.RenderTarget[0].RenderTargetWriteMask = D3D11_COLOR_WRITE_ENABLE_ALL;
  dev->CreateBlendState(&bd, &blend_off);
  bd.RenderTarget[0].BlendEnable = TRUE;
  bd.RenderTarget[0].SrcBlend = D3D11_BLEND_SRC_ALPHA; bd.RenderTarget[0].DestBlend = D3D11_BLEND_INV_SRC_ALPHA;
  bd.RenderTarget[0].BlendOp = D3D11_BLEND_OP_ADD;
  bd.RenderTarget[0].SrcBlendAlpha = D3D11_BLEND_ONE; bd.RenderTarget[0].DestBlendAlpha = D3D11_BLEND_ZERO;
  bd.RenderTarget[0].BlendOpAlpha = D3D11_BLEND_OP_ADD;
  dev->CreateBlendState(&bd, &blend_on);
  D3D11_DEPTH_STENCIL_DESC dd = {};
  dd.DepthEnable = TRUE; dd.DepthWriteMask = D3D11_DEPTH_WRITE_MASK_ALL; dd.DepthFunc = D3D11_COMPARISON_LESS_EQUAL;
  dev->CreateDepthStencilState(&dd, &z_on);
  dd.DepthEnable = FALSE;
  dev->CreateDepthStencilState(&dd, &z_off);
  D3D11_RASTERIZER_DESC rd = {};
  rd.FillMode = D3D11_FILL_SOLID; rd.CullMode = D3D11_CULL_NONE; rd.DepthClipEnable = TRUE;
  dev->CreateRasterizerState(&rd, &rs);

  ID3D11Texture2D *back = NULL;
  swap->GetBuffer(0, __uuidof(ID3D11Texture2D), (void **)&back);
  ID3D11RenderTargetView *back_rtv = NULL, *off_rtv = NULL;
  if (FAILED(hr = dev->CreateRenderTargetView(back, NULL, &back_rtv))) fail("CreateRenderTargetView(back)", hr);
  ID3D11Texture2D *dtex = make_tex(DXGI_FORMAT_D24_UNORM_S8_UINT, D3D11_BIND_DEPTH_STENCIL, D3D11_USAGE_DEFAULT, 0, NULL);
  ID3D11DepthStencilView *dsv = NULL;
  if (FAILED(hr = dev->CreateDepthStencilView(dtex, NULL, &dsv))) fail("CreateDepthStencilView", hr);

  ID3D11Texture2D *off_tex = make_tex(DXGI_FORMAT_B8G8R8A8_UNORM, D3D11_BIND_RENDER_TARGET, D3D11_USAGE_DEFAULT, 0, NULL);
  ID3D11Texture2D *stage = make_tex(DXGI_FORMAT_B8G8R8A8_UNORM, 0, D3D11_USAGE_STAGING, D3D11_CPU_ACCESS_READ, NULL);
  if (FAILED(hr = dev->CreateRenderTargetView(off_tex, NULL, &off_rtv))) fail("CreateRenderTargetView(offscreen)", hr);

  scene(FIXED_T, off_rtv, dsv);
  ctx->CopyResource(stage, off_tex);
  D3D11_MAPPED_SUBRESOURCE m;
  uint32_t crc = 0;
  if (SUCCEEDED(hr = ctx->Map(stage, 0, D3D11_MAP_READ, 0, &m))) { crc = save_readback((uint8_t *)m.pData, m.RowPitch); ctx->Unmap(stage, 0); }
  else lg("Map(staging) failed: 0x%08lx", (unsigned long)hr);

  Stats st;
  st.start();
  double t = 0;
  while (t < seconds && pump()) {
    scene((float)t, back_rtv, dsv);
    hr = swap->Present(0, 0);
    if (FAILED(hr)) lg("Present: 0x%08lx", (unsigned long)hr);
    t = st.frame();
  }
  st.report("ok", name, crc);
  return 0;
}
