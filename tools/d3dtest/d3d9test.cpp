// Direct3D 9 load test: fixed-function pipeline, 600 alpha-blended textured quads from a dynamic vertex buffer,
// 4096 depth-tested triangles, 8 translucent full-screen layers. Usage: d3d9test.exe [seconds] [output prefix]
#include <d3d9.h>
#include "common.h"

#define FVF (D3DFVF_XYZ | D3DFVF_DIFFUSE | D3DFVF_TEX1)

static IDirect3DDevice9 *dev;
static IDirect3DVertexBuffer9 *qvb, *mvb;
static IDirect3DIndexBuffer9 *mib;
static IDirect3DTexture9 *tex;

static void tm(D3DTRANSFORMSTATETYPE s, const Mat &m) { dev->SetTransform(s, (const D3DMATRIX *)m.m); }

static void scene(float t) {
  dev->Clear(0, NULL, D3DCLEAR_TARGET | D3DCLEAR_ZBUFFER, 0xff101830, 1.0f, 0);
  dev->BeginScene();
  dev->SetFVF(FVF);
  dev->SetRenderState(D3DRS_LIGHTING, FALSE);
  dev->SetRenderState(D3DRS_CULLMODE, D3DCULL_NONE);

  dev->SetRenderState(D3DRS_ZENABLE, TRUE);
  dev->SetRenderState(D3DRS_ALPHABLENDENABLE, FALSE);
  dev->SetTexture(0, NULL);
  dev->SetTextureStageState(0, D3DTSS_COLOROP, D3DTOP_SELECTARG1);
  dev->SetTextureStageState(0, D3DTSS_COLORARG1, D3DTA_DIFFUSE);
  dev->SetTextureStageState(0, D3DTSS_ALPHAOP, D3DTOP_SELECTARG1);
  dev->SetTextureStageState(0, D3DTSS_ALPHAARG1, D3DTA_DIFFUSE);
  tm(D3DTS_WORLD, mesh_world(t));
  tm(D3DTS_VIEW, mat_id());
  tm(D3DTS_PROJECTION, mesh_proj());
  dev->SetStreamSource(0, mvb, 0, sizeof(Vtx));
  dev->SetIndices(mib);
  dev->DrawIndexedPrimitive(D3DPT_TRIANGLELIST, 0, 0, MESH_VERTS, 0, MESH_IDX / 3);

  static Vtx q[MAXQV];
  int n = build_quads(q, t);
  void *p;
  qvb->Lock(0, 0, &p, D3DLOCK_DISCARD);
  memcpy(p, q, n * sizeof(Vtx));
  qvb->Unlock();
  dev->SetRenderState(D3DRS_ZENABLE, FALSE);
  dev->SetRenderState(D3DRS_ALPHABLENDENABLE, TRUE);
  dev->SetRenderState(D3DRS_SRCBLEND, D3DBLEND_SRCALPHA);
  dev->SetRenderState(D3DRS_DESTBLEND, D3DBLEND_INVSRCALPHA);
  dev->SetTexture(0, tex);
  dev->SetTextureStageState(0, D3DTSS_COLOROP, D3DTOP_MODULATE);
  dev->SetTextureStageState(0, D3DTSS_COLORARG1, D3DTA_TEXTURE);
  dev->SetTextureStageState(0, D3DTSS_COLORARG2, D3DTA_DIFFUSE);
  dev->SetTextureStageState(0, D3DTSS_ALPHAOP, D3DTOP_MODULATE);
  dev->SetTextureStageState(0, D3DTSS_ALPHAARG1, D3DTA_TEXTURE);
  dev->SetTextureStageState(0, D3DTSS_ALPHAARG2, D3DTA_DIFFUSE);
  dev->SetSamplerState(0, D3DSAMP_MINFILTER, D3DTEXF_LINEAR);
  dev->SetSamplerState(0, D3DSAMP_MAGFILTER, D3DTEXF_LINEAR);
  dev->SetSamplerState(0, D3DSAMP_ADDRESSU, D3DTADDRESS_CLAMP);
  dev->SetSamplerState(0, D3DSAMP_ADDRESSV, D3DTADDRESS_CLAMP);
  tm(D3DTS_WORLD, mat_id());
  tm(D3DTS_PROJECTION, mat_ortho_px());
  dev->SetStreamSource(0, qvb, 0, sizeof(Vtx));
  dev->DrawPrimitive(D3DPT_TRIANGLELIST, 0, n / 3);
  dev->EndScene();
}

int main(int argc, char **argv) {
  double seconds = argc > 1 ? atof(argv[1]) : 10;
  init_log("d3d9", argc > 2 ? argv[2] : "d3d9test");
  HWND hwnd = make_window("d3d9test");

  IDirect3D9 *d3d = Direct3DCreate9(D3D_SDK_VERSION);
  if (!d3d) fail("Direct3DCreate9", 0);
  D3DADAPTER_IDENTIFIER9 id = {};
  HRESULT hr = d3d->GetAdapterIdentifier(0, 0, &id);
  if (FAILED(hr)) fail("GetAdapterIdentifier", hr);
  lg("adapter: %s | driver %s | vendor 0x%04lx device 0x%04lx", id.Description, id.Driver, id.VendorId, id.DeviceId);
  D3DCAPS9 caps = {};
  d3d->GetDeviceCaps(0, D3DDEVTYPE_HAL, &caps);
  lg("caps: vs 0x%08lx ps 0x%08lx max_tex %lux%lu", caps.VertexShaderVersion, caps.PixelShaderVersion, caps.MaxTextureWidth, caps.MaxTextureHeight);

  D3DPRESENT_PARAMETERS pp = {};
  pp.Windowed = TRUE;
  pp.BackBufferWidth = W; pp.BackBufferHeight = H;
  pp.BackBufferFormat = D3DFMT_X8R8G8B8;
  pp.BackBufferCount = 1;
  pp.SwapEffect = D3DSWAPEFFECT_DISCARD;
  pp.hDeviceWindow = hwnd;
  pp.EnableAutoDepthStencil = TRUE;
  pp.AutoDepthStencilFormat = D3DFMT_D24S8;
  pp.PresentationInterval = D3DPRESENT_INTERVAL_IMMEDIATE;
  hr = d3d->CreateDevice(0, D3DDEVTYPE_HAL, hwnd, D3DCREATE_HARDWARE_VERTEXPROCESSING, &pp, &dev);
  lg("CreateDevice(hardware vp): hr=0x%08lx", (unsigned long)hr);
  if (FAILED(hr)) {
    hr = d3d->CreateDevice(0, D3DDEVTYPE_HAL, hwnd, D3DCREATE_SOFTWARE_VERTEXPROCESSING, &pp, &dev);
    lg("CreateDevice(software vp): hr=0x%08lx", (unsigned long)hr);
  }
  if (FAILED(hr)) fail("CreateDevice", hr);
  report_module("d3d9.dll");
  report_module("wined3d.dll");

  Vtx *mv = (Vtx *)malloc(sizeof(Vtx) * MESH_VERTS);
  uint16_t *mi = (uint16_t *)malloc(sizeof(uint16_t) * MESH_IDX);
  build_mesh(mv, mi);
  void *p;
  if (FAILED(hr = dev->CreateVertexBuffer(MAXQV * sizeof(Vtx), D3DUSAGE_DYNAMIC | D3DUSAGE_WRITEONLY, FVF, D3DPOOL_DEFAULT, &qvb, NULL))) fail("CreateVertexBuffer(quads)", hr);
  if (FAILED(hr = dev->CreateVertexBuffer(MESH_VERTS * sizeof(Vtx), D3DUSAGE_WRITEONLY, FVF, D3DPOOL_MANAGED, &mvb, NULL))) fail("CreateVertexBuffer(mesh)", hr);
  if (FAILED(hr = dev->CreateIndexBuffer(MESH_IDX * 2, D3DUSAGE_WRITEONLY, D3DFMT_INDEX16, D3DPOOL_MANAGED, &mib, NULL))) fail("CreateIndexBuffer", hr);
  mvb->Lock(0, 0, &p, 0); memcpy(p, mv, MESH_VERTS * sizeof(Vtx)); mvb->Unlock();
  mib->Lock(0, 0, &p, 0); memcpy(p, mi, MESH_IDX * 2); mib->Unlock();
  if (FAILED(hr = dev->CreateTexture(TEXSZ, TEXSZ, 1, 0, D3DFMT_A8R8G8B8, D3DPOOL_MANAGED, &tex, NULL))) fail("CreateTexture", hr);
  D3DLOCKED_RECT lr;
  tex->LockRect(0, &lr, NULL, 0);
  static uint32_t px[TEXSZ * TEXSZ];
  build_texture(px);
  for (int y = 0; y < TEXSZ; y++) memcpy((uint8_t *)lr.pBits + y * lr.Pitch, px + y * TEXSZ, TEXSZ * 4);
  tex->UnlockRect(0);

  IDirect3DSurface9 *rt, *ds, *sys, *back_rt, *back_ds;
  if (FAILED(hr = dev->CreateRenderTarget(W, H, D3DFMT_A8R8G8B8, D3DMULTISAMPLE_NONE, 0, FALSE, &rt, NULL))) fail("CreateRenderTarget", hr);
  if (FAILED(hr = dev->CreateDepthStencilSurface(W, H, D3DFMT_D24S8, D3DMULTISAMPLE_NONE, 0, FALSE, &ds, NULL))) fail("CreateDepthStencilSurface", hr);
  if (FAILED(hr = dev->CreateOffscreenPlainSurface(W, H, D3DFMT_A8R8G8B8, D3DPOOL_SYSTEMMEM, &sys, NULL))) fail("CreateOffscreenPlainSurface", hr);
  dev->GetRenderTarget(0, &back_rt);
  dev->GetDepthStencilSurface(&back_ds);

  dev->SetRenderTarget(0, rt);
  dev->SetDepthStencilSurface(ds);
  scene(FIXED_T);
  uint32_t crc = 0;
  if (FAILED(hr = dev->GetRenderTargetData(rt, sys))) lg("GetRenderTargetData failed: 0x%08lx", (unsigned long)hr);
  else if (SUCCEEDED(sys->LockRect(&lr, NULL, D3DLOCK_READONLY))) { crc = save_readback((uint8_t *)lr.pBits, lr.Pitch); sys->UnlockRect(); }
  dev->SetRenderTarget(0, back_rt);
  dev->SetDepthStencilSurface(back_ds);

  Stats st;
  st.start();
  double t = 0;
  while (t < seconds && pump()) {
    scene((float)t);
    hr = dev->Present(NULL, NULL, NULL, NULL);
    if (FAILED(hr)) lg("Present: 0x%08lx", (unsigned long)hr);
    t = st.frame();
  }
  st.report("ok", id.Description, crc);
  return 0;
}
