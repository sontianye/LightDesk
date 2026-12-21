#pragma once
#include <mfapi.h>
#include <mferror.h>
#include <mfidl.h>
#include <mftransform.h>
#include <wmcodecdsp.h>
#include <wrl/client.h>
using Microsoft::WRL::ComPtr;

#define REQUIRE_OK(expr)            \
  do {                              \
    if (FAILED(expr)) return false; \
  } while (0)

// Windows' inbox H.264 transform consumes one Annex B access unit at a time.
class Decoder {
  ComPtr<IMFTransform> decoder;
  ComPtr<IMFSample> decoded;
  DWORD capacity = 0;
  LONGLONG clock = 0;

  bool outputType() {
    for (DWORD i = 0;; i++) {
      ComPtr<IMFMediaType> type;
      REQUIRE_OK(decoder->GetOutputAvailableType(0, i, &type));
      GUID format;
      if (FAILED(type->GetGUID(MF_MT_SUBTYPE, &format)) ||
          format != MFVideoFormat_NV12)
        continue;
      REQUIRE_OK(decoder->SetOutputType(0, type.Get(), 0));
      REQUIRE_OK(
          MFGetAttributeSize(type.Get(), MF_MT_FRAME_SIZE, &width, &height));
      if (!width || !height || width > 4096 || height > 4096) return false;
      stride = MFGetAttributeUINT32(type.Get(), MF_MT_DEFAULT_STRIDE, width);
      MFT_OUTPUT_STREAM_INFO info{};
      REQUIRE_OK(decoder->GetOutputStreamInfo(0, &info));
      capacity = info.cbSize;
      if (stride < width || stride > 8192 || capacity > 64 * 1024 * 1024)
        return false;
      decoded.Reset();
      REQUIRE_OK(MFCreateSample(&decoded));
      ComPtr<IMFMediaBuffer> mem;
      REQUIRE_OK(MFCreateMemoryBuffer(capacity, &mem));
      REQUIRE_OK(decoded->AddBuffer(mem.Get()));
      return true;
    }
  }

 public:
  UINT width = 0, height = 0, stride = 0;
  bool start(UINT w, UINT h, UINT fps) {
    REQUIRE_OK(CoCreateInstance(CLSID_CMSH264DecoderMFT, nullptr,
                                CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&decoder)));
    ComPtr<IMFAttributes> attrs;
    if (SUCCEEDED(decoder->GetAttributes(&attrs)))
      attrs->SetUINT32(MF_LOW_LATENCY, TRUE);
    ComPtr<IMFMediaType> type;
    REQUIRE_OK(MFCreateMediaType(&type));
    REQUIRE_OK(type->SetGUID(MF_MT_MAJOR_TYPE, MFMediaType_Video));
    REQUIRE_OK(type->SetGUID(MF_MT_SUBTYPE, MFVideoFormat_H264));
    REQUIRE_OK(MFSetAttributeSize(type.Get(), MF_MT_FRAME_SIZE, w, h));
    REQUIRE_OK(MFSetAttributeRatio(type.Get(), MF_MT_FRAME_RATE, fps, 1));
    REQUIRE_OK(
        type->SetUINT32(MF_MT_INTERLACE_MODE, MFVideoInterlace_Progressive));
    REQUIRE_OK(decoder->SetInputType(0, type.Get(), 0));
    if (!outputType()) return false;
    REQUIRE_OK(decoder->ProcessMessage(MFT_MESSAGE_NOTIFY_BEGIN_STREAMING, 0));
    REQUIRE_OK(decoder->ProcessMessage(MFT_MESSAGE_NOTIFY_START_OF_STREAM, 0));
    return true;
  }
  template <class Present>
  bool decode(const BYTE* data, DWORD len, UINT fps, Present present) {
    ComPtr<IMFSample> sample;
    ComPtr<IMFMediaBuffer> packet;
    REQUIRE_OK(MFCreateSample(&sample));
    REQUIRE_OK(MFCreateMemoryBuffer(len, &packet));
    BYTE* dest = nullptr;
    REQUIRE_OK(packet->Lock(&dest, nullptr, nullptr));
    memcpy(dest, data, len);
    packet->Unlock();
    REQUIRE_OK(packet->SetCurrentLength(len));
    REQUIRE_OK(sample->AddBuffer(packet.Get()));
    sample->SetSampleTime(clock);
    sample->SetSampleDuration(10000000 / fps);
    clock += 10000000 / fps;
    REQUIRE_OK(decoder->ProcessInput(0, sample.Get(), 0));
    for (;;) {
      MFT_OUTPUT_DATA_BUFFER out{};
      out.pSample = decoded.Get();
      DWORD flags = 0;
      HRESULT status = decoder->ProcessOutput(0, 1, &out, &flags);
      if (out.pEvents) out.pEvents->Release();
      if (status == MF_E_TRANSFORM_NEED_MORE_INPUT) return true;
      if (status == MF_E_TRANSFORM_STREAM_CHANGE) {
        if (!outputType()) return false;
        continue;
      }
      REQUIRE_OK(status);
      ComPtr<IMFMediaBuffer> frame;
      REQUIRE_OK(decoded->GetBufferByIndex(0, &frame));
      BYTE* src = nullptr;
      DWORD n = 0;
      REQUIRE_OK(frame->Lock(&src, nullptr, &n));
      bool valid = n >= stride * height * 3 / 2;
      if (valid) present(src, width, height, stride);
      frame->Unlock();
      frame->SetCurrentLength(0);
      if (!valid) return false;
    }
  }
};
