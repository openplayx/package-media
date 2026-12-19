// Exercises the real Windows VideoOutput texture callbacks. The fake
// registrar plays Flutter's role so the render request is timed deterministically.
#include "video_output.h"

#include <iostream>
#include <stdexcept>

namespace {

class TestTextureRegistrar : public flutter::TextureRegistrar {
 public:
  int64_t RegisterTexture(flutter::TextureVariant* texture) override {
    this->texture = texture;
    return 1;
  }

  bool MarkTextureFrameAvailable(int64_t) override { return true; }

  void UnregisterTexture(int64_t, std::function<void()> callback) override {
    texture = nullptr;
    if (callback) callback();
  }

  bool UnregisterTexture(int64_t id) override {
    UnregisterTexture(id, nullptr);
    return true;
  }

  flutter::TextureVariant* texture = nullptr;
};

TestTextureRegistrar* test_registrar = nullptr;
int registration_requests = 0;
std::exception_ptr registration_error;

}  // namespace

// Only the Flutter registrar is substituted; VideoOutput, ANGLE and libmpv
// are the same sources/libraries used by the Windows plugin.
flutter::PluginRegistrar::PluginRegistrar(FlutterDesktopPluginRegistrarRef ref)
    : registrar_(ref) {
  auto textures = std::make_unique<TestTextureRegistrar>();
  test_registrar = textures.get();
  texture_registrar_ = std::move(textures);
}

flutter::PluginRegistrar::~PluginRegistrar() = default;
void flutter::PluginRegistrar::ClearPlugins() { plugins_.clear(); }

FlutterDesktopViewRef FlutterDesktopPluginRegistrarGetView(
    FlutterDesktopPluginRegistrarRef) {
  return nullptr;
}

void MediaKitVideoTestAfterTextureRegistration() {
  auto* texture = test_registrar->texture;
  ++registration_requests;
  try {
    // The registration thread cannot proceed until the callback has run.
    // Before the descriptor is ready, a null result is allowed; throwing isn't.
    std::async(std::launch::async, [texture] {
      if (!texture) throw std::runtime_error("Expected a registered texture");
      if (auto* gpu = std::get_if<flutter::GpuSurfaceTexture>(texture)) {
        gpu->ObtainDescriptor(64, 48);
      } else {
        std::get<flutter::PixelBufferTexture>(*texture).CopyPixelBuffer(64, 48);
      }
    }).get();
  } catch (...) {
    registration_error = std::current_exception();
  }
}

int TestRegistration(bool hardware) {
  const char* path = hardware ? "GPU" : "software";
  registration_requests = 0;
  registration_error = nullptr;
  std::unique_ptr<mpv_handle, decltype(&mpv_terminate_destroy)> mpv(
      mpv_create(), &mpv_terminate_destroy);
  if (!mpv || mpv_initialize(mpv.get()) < 0) {
    std::cerr << "SETUP FAILED: could not initialize libmpv\n";
    return 2;
  }

  flutter::PluginRegistrarWindows registrar(nullptr);
  {
    ThreadPool worker(1);
    VideoOutput output(reinterpret_cast<int64_t>(mpv.get()), {64, 48, hardware},
                       &registrar, &worker);
    auto* texture = test_registrar->texture;
    if (registration_requests != 1 || !texture ||
        std::holds_alternative<flutter::GpuSurfaceTexture>(*texture) != hardware) {
      std::cerr << "SETUP FAILED: expected one " << path << " registration\n";
      return 2;
    }
    if (hardware) {
      const auto* frame = std::get<flutter::GpuSurfaceTexture>(*texture)
                              .ObtainDescriptor(64, 48);
      if (!frame || !frame->handle || frame->width != 64 || frame->height != 48) {
        std::cerr << "FAIL: published GPU texture must have a valid descriptor\n";
        return 1;
      }
    } else {
      const auto* frame = std::get<flutter::PixelBufferTexture>(*texture)
                              .CopyPixelBuffer(64, 48);
      if (!frame || !frame->buffer || frame->width != 64 || frame->height != 48) {
        std::cerr << "FAIL: published software texture must have a valid buffer\n";
        return 1;
      }
    }
  }

  if (registration_error) {
    try {
      std::rethrow_exception(registration_error);
    } catch (const std::out_of_range& error) {
      std::cerr << "FAIL: " << path << " callback threw std::out_of_range: "
                << error.what() << '\n';
    } catch (const std::exception& error) {
      std::cerr << "FAIL: " << path << " callback threw: " << error.what() << '\n';
    } catch (...) {
      std::cerr << "FAIL: " << path << " callback threw a non-standard exception\n";
    }
    return 1;
  }
  std::cout << "PASS: " << path << " callback tolerates in-progress registration\n";
  return 0;
}

int main() {
  const int gpu_result = TestRegistration(true);
  const int software_result = TestRegistration(false);
  return gpu_result != 0 ? gpu_result : software_result;
}
