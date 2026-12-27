// Keeps WebRTC from handing the microphone to Windows' own echo removal.
//
// When it finds that part of Windows (the "Voice Capture DSP"), it records with it
// whenever a call asks for echo removal. That part records at 16 kHz, so a voice loses
// everything above 8 kHz. WebRTC's own echo removal keeps the full range, and is what the
// app uses on Linux. The library has no option for this.
//
// WebRTC looks for the part once, while its factory is made. So this answers in place of
// the part, inside this program only, that it isn't there.
#pragma once

#ifdef _WIN32

// Otherwise windows.h makes macros of min and max, which breaks other headers.
#ifndef NOMINMAX
#define NOMINMAX
#endif
// The two below need it first.
#include <windows.h>

#include <objbase.h>
#include <wmcodecdsp.h>

#include <thread>

namespace null9 {

class OwnEchoRemoval {
 public:
  // Keep it alive while WebRTC's factory is made.
  OwnEchoRemoval() {
    // WebRTC looks from a thread of the multithreaded kind, and COM keeps the
    // registrations of each kind apart. The app's main thread is of the other kind.
    has_mta_ = SUCCEEDED(CoIncrementMTAUsage(&mta_));
    std::thread([this] {
      is_registered_ = SUCCEEDED(CoRegisterClassObject(
          __uuidof(CWMAudioAEC), &refusal_, CLSCTX_INPROC_SERVER,
          REGCLS_MULTIPLEUSE, &registration_));
    }).join();
  }

  ~OwnEchoRemoval() {
    std::thread([this] {
      if (is_registered_)
        CoRevokeClassObject(registration_);
    }).join();
    if (has_mta_)
      CoDecrementMTAUsage(mta_);
  }

  OwnEchoRemoval(const OwnEchoRemoval&) = delete;
  OwnEchoRemoval& operator=(const OwnEchoRemoval&) = delete;

  bool is_registered() const { return is_registered_; }

 private:
  // Never counts references, because it lives as long as the registration.
  class Refusal : public IClassFactory {
   public:
    HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void** out) override {
      if (out == nullptr)
        return E_POINTER;
      if (id == __uuidof(IUnknown) || id == __uuidof(IClassFactory)) {
        *out = static_cast<IClassFactory*>(this);
        return S_OK;
      }
      *out = nullptr;
      return E_NOINTERFACE;
    }
    ULONG STDMETHODCALLTYPE AddRef() override { return 2; }
    ULONG STDMETHODCALLTYPE Release() override { return 1; }
    HRESULT STDMETHODCALLTYPE CreateInstance(IUnknown*, REFIID,
                                             void** out) override {
      if (out != nullptr)
        *out = nullptr;
      return CLASS_E_CLASSNOTAVAILABLE;
    }
    HRESULT STDMETHODCALLTYPE LockServer(BOOL) override { return S_OK; }
  };

  Refusal refusal_;
  CO_MTA_USAGE_COOKIE mta_ = nullptr;
  DWORD registration_ = 0;
  bool has_mta_ = false;
  bool is_registered_ = false;
};

}  // namespace null9

#endif  // _WIN32
