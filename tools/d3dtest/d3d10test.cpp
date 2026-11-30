// Direct3D 10 version of d3d11test.cpp: the same scene through d3d10.dll and d3d10core.dll.
// Usage: d3d10test.exe [seconds] [output prefix]
#include <d3d10.h>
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

static ID3D10Device *dev;
#define ctx dev
static ID3D10Buffer *qvb, *mvb, *mib, *cb;
static ID3D10VertexShader *vs;
static ID3D10PixelShader *ps_tex, *ps_flat;
static ID3D10InputLayout *layout;
static ID3D10ShaderResourceView *srv;
static ID3D10SamplerState *smp;
static ID3D10BlendState *blend_on, *blend_off;
static ID3D10DepthStencilState *z_on, *z_off;
static ID3D10RasterizerState *rs;
static const float ones[4] = {1, 1, 1, 1};

static ID3DBlob *compile(pD3DCompile fn, const char *entry, const char *target) {
  ID3DBlob *code = NULL, *err = NULL;
  HRESULT hr = fn(hlsl, strlen(hlsl), "d3d10test", NULL, NULL, entry, target, 0, 0, &code, &err);
  if (FAILED(hr)) {
    lg("D3DCompile(%s,%s): hr=0x%08lx %s", entry, target, (unsigned long)hr, err ? (const char *)err->GetBufferPointer() : "");
    fail("D3DCompile", hr);
  }
  return code;
}

static void set_matrix(const Mat &m) { dev->UpdateSubresource(cb, 0, NULL, m.m, 0, 0); }

static void scene(float t, ID3D10RenderTargetView *rtv, ID3D10DepthStencilView *dsv) {
  static const float clear[4] = {0x10 / 255.0f, 0x18 / 255.0f, 0x30 / 255.0f, 1};
  D3D10_VIEWPORT vp = {0, 0, W, H, 0, 1};
  ctx->OMSetRenderTargets(1, &rtv, dsv);
  ctx->RSSetViewports(1, &vp);
  ctx->RSSetState(rs);
  ctx->ClearRenderTargetView(rtv, clear);
  ctx->ClearDepthStencilView(dsv, D3D10_CLEAR_DEPTH, 1.0f, 0);
  ctx->IASetInputLayout(layout);
  ctx->IASetPrimitiveTopology(D3D10_PRIMITIVE_TOPOLOGY_TRIANGLELIST);
  ctx->VSSetShader(vs);
  ctx->VSSetConstantBuffers(0, 1, &cb);
  ctx->PSSetSamplers(0, 1, &smp);
  UINT stride = sizeof(Vtx), off = 0;

  set_matrix(mat_mul(mesh_world(t), mesh_proj()));
  ctx->PSSetShader(ps_flat);
  ctx->OMSetBlendState(blend_off, ones, 0xffffffff);
  ctx->OMSetDepthStencilState(z_on, 0);
  ctx->IASetVertexBuffers(0, 1, &mvb, &stride, &off);
  ctx->IASetIndexBuffer(mib, DXGI_FORMAT_R16_UINT, 0);
  ctx->DrawIndexed(MESH_IDX, 0, 0);

  static Vtx q[MAXQV];
  int n = build_quads(q, t);
  void *m = NULL;
  qvb->Map(D3D10_MAP_WRITE_DISCARD, 0, &m);
  memcpy(m, q, n * sizeof(Vtx));
  qvb->Unmap();
  set_matrix(mat_ortho_px());
  ctx->PSSetShader(ps_tex);
  ctx->PSSetShaderResources(0, 1, &srv);
  ctx->OMSetBlendState(blend_on, ones, 0xffffffff);
  ctx->OMSetDepthStencilState(z_off, 0);
  ctx->IASetVertexBuffers(0, 1, &qvb, &stride, &off);
  ctx->Draw(n, 0);
}

static ID3D10Buffer *make_buffer(UINT size, UINT bind, D3D10_USAGE usage, const void *data) {
  D3D10_BUFFER_DESC d = {};
  d.ByteWidth = size; d.BindFlags = bind; d.Usage = usage;
  d.CPUAccessFlags = usage == D3D10_USAGE_DYNAMIC ? D3D10_CPU_ACCESS_WRITE : 0;
  D3D10_SUBRESOURCE_DATA sd = {data, 0, 0};
  ID3D10Buffer *b = NULL;
  HRESULT hr = dev->CreateBuffer(&d, data ? &sd : NULL, &b);
  if (FAILED(hr)) fail("CreateBuffer", hr);
  return b;
}

static ID3D10Texture2D *make_tex(DXGI_FORMAT f, UINT bind, D3D10_USAGE usage, UINT cpu, const void *data) {
  D3D10_TEXTURE2D_DESC d = {};
  d.Width = data ? TEXSZ : W; d.Height = data ? TEXSZ : H; d.MipLevels = 1; d.ArraySize = 1; d.Format = f;
  d.SampleDesc.Count = 1; d.Usage = usage; d.BindFlags = bind; d.CPUAccessFlags = cpu;
  D3D10_SUBRESOURCE_DATA sd = {data, TEXSZ * 4, 0};
  ID3D10Texture2D *t = NULL;
  HRESULT hr = dev->CreateTexture2D(&d, data ? &sd : NULL, &t);
  if (FAILED(hr)) fail("CreateTexture2D", hr);
  return t;
}

int main(int argc, char **argv) {
  double seconds = argc > 1 ? atof(argv[1]) : 10;
  init_log("d3d10", argc > 2 ? argv[2] : "d3d10test");
  HWND hwnd = make_window("d3d10test");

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
  IDXGISwapChain *swap = NULL;
  hr = D3D10CreateDeviceAndSwapChain(ad, D3D10_DRIVER_TYPE_HARDWARE, NULL, 0, D3D10_SDK_VERSION, &sc, &swap, &dev);
  lg("D3D10CreateDeviceAndSwapChain: hr=0x%08lx", (unsigned long)hr);
  if (FAILED(hr)) fail("D3D10CreateDeviceAndSwapChain", hr);
  report_module("d3d10.dll");
  report_module("d3d10core.dll");
  report_module("d3d11.dll");
  report_module("dxgi.dll");
  report_module("wined3d.dll");

  HMODULE comp = LoadLibraryA("d3dcompiler_47.dll");
  pD3DCompile compile_fn = comp ? (pD3DCompile)GetProcAddress(comp, "D3DCompile") : NULL;
  if (!compile_fn) fail("load d3dcompiler_47.dll", GetLastError());
  const char *vt = "vs_4_0", *pt = "ps_4_0";
  ID3DBlob *vsb = compile(compile_fn, "vs", vt), *p1 = compile(compile_fn, "ps_tex", pt), *p2 = compile(compile_fn, "ps_flat", pt);
  if (FAILED(hr = dev->CreateVertexShader(vsb->GetBufferPointer(), vsb->GetBufferSize(), &vs))) fail("CreateVertexShader", hr);
  if (FAILED(hr = dev->CreatePixelShader(p1->GetBufferPointer(), p1->GetBufferSize(), &ps_tex))) fail("CreatePixelShader", hr);
  if (FAILED(hr = dev->CreatePixelShader(p2->GetBufferPointer(), p2->GetBufferSize(), &ps_flat))) fail("CreatePixelShader", hr);
  D3D10_INPUT_ELEMENT_DESC il[] = {
      {"POSITION", 0, DXGI_FORMAT_R32G32B32_FLOAT, 0, 0, D3D10_INPUT_PER_VERTEX_DATA, 0},
      {"COLOR", 0, DXGI_FORMAT_B8G8R8A8_UNORM, 0, 12, D3D10_INPUT_PER_VERTEX_DATA, 0},
      {"TEXCOORD", 0, DXGI_FORMAT_R32G32_FLOAT, 0, 16, D3D10_INPUT_PER_VERTEX_DATA, 0}};
  if (FAILED(hr = dev->CreateInputLayout(il, 3, vsb->GetBufferPointer(), vsb->GetBufferSize(), &layout))) fail("CreateInputLayout", hr);

  Vtx *mv = (Vtx *)malloc(sizeof(Vtx) * MESH_VERTS);
  uint16_t *mi = (uint16_t *)malloc(sizeof(uint16_t) * MESH_IDX);
  build_mesh(mv, mi);
  mvb = make_buffer(MESH_VERTS * sizeof(Vtx), D3D10_BIND_VERTEX_BUFFER, D3D10_USAGE_IMMUTABLE, mv);
  mib = make_buffer(MESH_IDX * 2, D3D10_BIND_INDEX_BUFFER, D3D10_USAGE_IMMUTABLE, mi);
  qvb = make_buffer(MAXQV * sizeof(Vtx), D3D10_BIND_VERTEX_BUFFER, D3D10_USAGE_DYNAMIC, NULL);
  cb = make_buffer(64, D3D10_BIND_CONSTANT_BUFFER, D3D10_USAGE_DEFAULT, NULL);

  static uint32_t px[TEXSZ * TEXSZ];
  build_texture(px);
  ID3D10Texture2D *tx = make_tex(DXGI_FORMAT_B8G8R8A8_UNORM, D3D10_BIND_SHADER_RESOURCE, D3D10_USAGE_IMMUTABLE, 0, px);
  if (FAILED(hr = dev->CreateShaderResourceView(tx, NULL, &srv))) fail("CreateShaderResourceView", hr);

  D3D10_SAMPLER_DESC sd = {};
  sd.Filter = D3D10_FILTER_MIN_MAG_MIP_LINEAR; sd.AddressU = sd.AddressV = sd.AddressW = D3D10_TEXTURE_ADDRESS_CLAMP;
  sd.ComparisonFunc = D3D10_COMPARISON_NEVER; sd.MaxLOD = D3D10_FLOAT32_MAX;
  dev->CreateSamplerState(&sd, &smp);
  D3D10_BLEND_DESC bd = {};
  bd.RenderTargetWriteMask[0] = D3D10_COLOR_WRITE_ENABLE_ALL;
  bd.SrcBlend = D3D10_BLEND_ONE; bd.DestBlend = D3D10_BLEND_ZERO; bd.BlendOp = D3D10_BLEND_OP_ADD;
  bd.SrcBlendAlpha = D3D10_BLEND_ONE; bd.DestBlendAlpha = D3D10_BLEND_ZERO; bd.BlendOpAlpha = D3D10_BLEND_OP_ADD;
  dev->CreateBlendState(&bd, &blend_off);
  bd.BlendEnable[0] = TRUE;
  bd.SrcBlend = D3D10_BLEND_SRC_ALPHA; bd.DestBlend = D3D10_BLEND_INV_SRC_ALPHA;
  dev->CreateBlendState(&bd, &blend_on);
  D3D10_DEPTH_STENCIL_DESC dd = {};
  dd.DepthEnable = TRUE; dd.DepthWriteMask = D3D10_DEPTH_WRITE_MASK_ALL; dd.DepthFunc = D3D10_COMPARISON_LESS_EQUAL;
  dev->CreateDepthStencilState(&dd, &z_on);
  dd.DepthEnable = FALSE;
  dev->CreateDepthStencilState(&dd, &z_off);
  D3D10_RASTERIZER_DESC rd = {};
  rd.FillMode = D3D10_FILL_SOLID; rd.CullMode = D3D10_CULL_NONE; rd.DepthClipEnable = TRUE;
  dev->CreateRasterizerState(&rd, &rs);

  ID3D10Texture2D *back = NULL;
  swap->GetBuffer(0, __uuidof(ID3D10Texture2D), (void **)&back);
  ID3D10RenderTargetView *back_rtv = NULL, *off_rtv = NULL;
  if (FAILED(hr = dev->CreateRenderTargetView(back, NULL, &back_rtv))) fail("CreateRenderTargetView(back)", hr);
  ID3D10Texture2D *dtex = make_tex(DXGI_FORMAT_D24_UNORM_S8_UINT, D3D10_BIND_DEPTH_STENCIL, D3D10_USAGE_DEFAULT, 0, NULL);
  ID3D10DepthStencilView *dsv = NULL;
  if (FAILED(hr = dev->CreateDepthStencilView(dtex, NULL, &dsv))) fail("CreateDepthStencilView", hr);

  ID3D10Texture2D *off_tex = make_tex(DXGI_FORMAT_B8G8R8A8_UNORM, D3D10_BIND_RENDER_TARGET, D3D10_USAGE_DEFAULT, 0, NULL);
  ID3D10Texture2D *stage = make_tex(DXGI_FORMAT_B8G8R8A8_UNORM, 0, D3D10_USAGE_STAGING, D3D10_CPU_ACCESS_READ, NULL);
  if (FAILED(hr = dev->CreateRenderTargetView(off_tex, NULL, &off_rtv))) fail("CreateRenderTargetView(offscreen)", hr);

  scene(FIXED_T, off_rtv, dsv);
  ctx->CopyResource(stage, off_tex);
  D3D10_MAPPED_TEXTURE2D m;
  uint32_t crc = 0;
  if (SUCCEEDED(hr = stage->Map(0, D3D10_MAP_READ, 0, &m))) { crc = save_readback((uint8_t *)m.pData, m.RowPitch); stage->Unmap(0); }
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
