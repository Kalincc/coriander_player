// Optional offline worker. No Flutter engine, audio output device or network.
#include <windows.h>
#include <winrt/Windows.AI.MachineLearning.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <algorithm>
#include <array>
#include <cmath>
#include <complex>
#include <filesystem>
#include <iostream>
#include <string>
#include <vector>

namespace ml = winrt::Windows::AI::MachineLearning;
namespace fs = std::filesystem;
using Bytes = unsigned long long;
constexpr double pi = 3.141592653589793;
constexpr int frames = 128, bands = 96, samples = 512 + 256 * (frames - 1);
constexpr int dimensions = 1280;
constexpr DWORD unicode = 0x80000000, decodeFloat = 0x200100;

struct ChannelInfo {
  DWORD rate, channels, flags, type, resolution, plugin, sample;
  const char* filename;
};

// Only the child owns these handles. A malformed or stalled decoder can be
// terminated without invalidating any handle in the player.
class Decoder {
  HMODULE dll;
  template<typename T> T api(const char* name) {
    auto fn = GetProcAddress(dll, name);
    if (!fn) throw std::runtime_error(name);
    return reinterpret_cast<T>(fn);
  }
  using Init = BOOL(WINAPI*)(int, DWORD, DWORD, HWND, void*);
  using Load = DWORD(WINAPI*)(const void*, DWORD);
  using Open = DWORD(WINAPI*)(BOOL, const void*, Bytes, Bytes, DWORD);
  using Info = BOOL(WINAPI*)(DWORD, ChannelInfo*);
  using Length = Bytes(WINAPI*)(DWORD, DWORD);
  using Seek = BOOL(WINAPI*)(DWORD, Bytes, DWORD);
  using Read = DWORD(WINAPI*)(DWORD, void*, DWORD);
  using Release = BOOL(WINAPI*)(DWORD);

 public:
  explicit Decoder(const fs::path& dir) : dll(LoadLibraryExW(
      (dir / L"bass.dll").c_str(), nullptr, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR |
      LOAD_LIBRARY_SEARCH_SYSTEM32)) {
    if (!dll || !api<Init>("BASS_Init")(0, 44100, 0, nullptr, nullptr))
      throw std::runtime_error("decoder");
    auto load = api<Load>("BASS_PluginLoad");
    for (auto plugin : {L"bassflac.dll", L"bassape.dll", L"bassdsd.dll",
                        L"bassopus.dll", L"basswv.dll", L"bassmidi.dll"})
      load((dir / plugin).c_str(), unicode);
  }

  std::vector<std::vector<float>> clips(const wchar_t* path) {
    DWORD stream = api<Open>("BASS_StreamCreateFile")(FALSE, path, 0, 0,
                                                       unicode | decodeFloat);
    if (!stream) return {};
    struct Guard {
      DWORD stream;
      Release release;
      ~Guard() { release(stream); }
    } guard{stream, api<Release>("BASS_StreamFree")};
    ChannelInfo info{};
    if (!api<Info>("BASS_ChannelGetInfo")(stream, &info) ||
        !info.channels || info.channels > 8 || info.rate < 8000 || info.rate > 384000)
      return {};
    const auto length = api<Length>("BASS_ChannelGetLength")(stream, 0);
    if (length == ~Bytes(0)) return {};
    const DWORD stride = info.channels * sizeof(float);
    const double ratio = info.rate / 16000.0;
    const DWORD count = static_cast<DWORD>(std::ceil(samples * ratio)) + 2;
    const auto total = length / stride;
    if (total < count) return {};
    std::vector<float> pcm(count * info.channels), mono(count);
    std::vector<std::vector<float>> result;
    for (int percent : {20, 50, 80}) {
      if (total < count * 4 && percent != 50) continue;
      const Bytes start = (total - count) * percent / 100;
      if (start && !api<Seek>("BASS_ChannelSetPosition")(stream, start * stride, 0))
        continue;
      const auto read = api<Read>("BASS_ChannelGetData")(stream, pcm.data(), count * stride);
      if (read != count * stride) continue;
      for (DWORD i = 0; i < count; i++) {
        double sum = 0;
        for (DWORD ch = 0; ch < info.channels; ch++)
          sum += pcm[i * info.channels + ch];
        mono[i] = static_cast<float>(sum / info.channels);
      }
      // Area resampling integrates source samples over each output interval.
      std::vector<float> clip(samples);
      double energy = 0;
      for (int i = 0; i < samples; i++) {
        const double a = i * ratio, b = (i + 1) * ratio;
        double sum = 0;
        for (int k = static_cast<int>(a); k < b; ++k)
          sum += mono[k] * (std::min(k + 1.0, b) - std::max(double(k), a));
        clip[i] = static_cast<float>(sum / ratio);
        energy += clip[i] * clip[i];
      }
      if (std::isfinite(energy) && energy > samples * 1e-9)
        result.push_back(std::move(clip));
    }
    return result;
  }
};

// Discogs-EffNet input: 16 kHz mono, 512-sample Hann, 256 hop, Slaney mel
// bands with unit-area triangles and log10(1 + 10000 * power).
class Spectrum {
  using Complex = std::complex<double>;
  std::array<double,512> window{};
  std::array<Complex,256> roots{};
  std::array<std::vector<std::pair<int,double>>,bands> filters;

 public:
  Spectrum() {
    for (int i=0; i<512; ++i) window[i] = .5 - .5 * std::cos(2*pi*i/511);
    for (int i=0; i<256; ++i) roots[i] = std::polar(1.0, -2*pi*i/512);
    auto hz = [](int i) {
      const double step = std::log(6.4) / 27;
      const double mel = i * (15 + std::log(8.0)/step) / (bands+1);
      return mel <= 15 ? mel * 1000/15 : 1000 * std::exp((mel-15)*step);
    };
    for (int m=0; m<bands; ++m) {
      const double a=hz(m), b=hz(m+1), c=hz(m+2);
      for (int k=0; k<=256; ++k) {
        const double f=k*16000.0/512;
        if (f > a && f < c)
          filters[m].emplace_back(k, 2*std::min((f-a)/(b-a),(c-f)/(c-b))/(c-a));
      }
    }
  }

  std::vector<float> transform(const std::vector<float>& clip) const {
    std::vector<float> mel(frames*bands);
    std::array<Complex,512> x;
    for (int t=0; t<frames; ++t) {
      for (int i=0; i<512; ++i) x[i] = clip[t*256+i]*window[i];
      for (int i=1,j=0; i<512; ++i) {
        int bit=256;
        for (; j & bit; bit>>=1) j ^= bit;
        j ^= bit;
        if (i < j) std::swap(x[i],x[j]);
      }
      for (int n=2; n<=512; n*=2) {
        for (int offset=0; offset<512; offset+=n) {
          for (int i=0; i<n/2; ++i) {
            auto& a=x[offset+i];
            auto& b=x[offset+i+n/2];
            const auto v=b*roots[i*512/n];
            b=a-v;
            a+=v;
          }
        }
      }
      for (int m=0; m<bands; ++m) {
        double value=0;
        for (const auto& [k,weight]: filters[m]) value += weight*std::norm(x[k]);
        mel[t*bands+m] = static_cast<float>(std::log10(1+10000*value));
      }
    }
    return mel;
  }
};

std::string embedding(ml::LearningModelSession const& session, Decoder& decoder,
                      const Spectrum& spectrum, const std::string& file) {
  std::array<float,dimensions> sum{};
  for (const auto& clip: decoder.clips(winrt::to_hstring(file).c_str())) {
    auto mel = spectrum.transform(clip);
    ml::LearningModelBinding binding(session);
    binding.Bind(L"melspectrogram", ml::TensorFloat::CreateFromArray({1,frames,bands},mel));
    auto output=session.Evaluate(binding,L"").Outputs().Lookup(L"embeddings")
        .as<ml::TensorFloat>().GetAsVectorView();
    std::array<float,dimensions> values{};
    if (output.Size()!=dimensions || output.GetMany(0,values)!=dimensions) return "-";
    for (int i=0;i<dimensions;++i) sum[i]+=values[i];
  }
  float peak=0;
  for (float value:sum) {
    if (!std::isfinite(value)) return "-";
    peak=std::max(peak,std::abs(value));
  }
  if (!peak) return "-";
  constexpr char hex[]="0123456789abcdef";
  std::string encoded;
  encoded.reserve(dimensions*2);
  for (float value:sum) {
    auto q=static_cast<unsigned char>(std::lround(127*value/peak));
    encoded+=hex[q>>4];
    encoded+=hex[q&15];
  }
  return encoded;
}

int wmain(int argc, wchar_t** argv) {
  if (argc!=2) return 1;
  try {
    SetPriorityClass(GetCurrentProcess(),IDLE_PRIORITY_CLASS);
    winrt::init_apartment();
    wchar_t exe[32768]{};
    if (!GetModuleFileNameW(nullptr,exe,32768)) return 2;
    Decoder decoder(fs::path(exe).parent_path()/L"BASS");
    Spectrum spectrum;
    auto model=ml::LearningModel::LoadFromFilePath(argv[1]);
    ml::LearningModelSessionOptions options;
    options.BatchSizeOverride(1);
    ml::LearningModelSession session(model,ml::LearningModelDevice(
        ml::LearningModelDeviceKind::Cpu),options);
    std::cout<<"ready"<<std::endl;
    std::string path;
    while (std::getline(std::cin,path)) {
      try { std::cout<<embedding(session,decoder,spectrum,path)<<std::endl; }
      catch (...) { std::cout<<"-"<<std::endl; }
    }
  } catch (...) { return 3; }
  return 0;
}