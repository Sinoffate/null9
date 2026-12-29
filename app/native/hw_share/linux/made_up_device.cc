// Lets libva-drm take any device for a graphics card. It asks libdrm, and what a program has
// itself comes before its libraries. Only for the test with made_up_driver.cc.
extern "C" __attribute__((visibility("default"))) int drmGetNodeTypeFromFd(int) {
  constexpr int kRenderNode = 2;
  return kRenderNode;
}
