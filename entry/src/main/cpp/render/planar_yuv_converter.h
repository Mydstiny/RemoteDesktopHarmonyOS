#pragma once
#include "planar_video_frame.h"
#include <EGL/egl.h>
#include <GLES3/gl3.h>
#include <thread>

namespace Render {
struct PlanarGlResult {
    bool ok=false;
    std::string error;
    GLenum glError=GL_NO_ERROR;
    GLuint texture=0; // Borrowed: this owner/context only, until next convert/reset.
    uint64_t serial=0;
    MediaFrameIdentity identity;
    PlanarVideoFormat sourceFormat;
    size_t texturePayloadBytes=0;
    std::array<GLint,3> attachmentBits{};
};
// Matrix conversion only: no display color management, HDR transfer or tone map.
// Calls and destruction must be serialized on the initializing GL owner thread.
class PlanarYuvConverter final {
public:
    PlanarYuvConverter()=default;
    ~PlanarYuvConverter();
    PlanarYuvConverter(const PlanarYuvConverter&)=delete;
    PlanarYuvConverter& operator=(const PlanarYuvConverter&)=delete;
    PlanarGlResult convert(std::shared_ptr<const PlanarVideoFrame> frame,const MediaFrameIdentity& current);
    bool readback10(std::vector<uint32_t>& rgba,std::string& error);
    bool reset(); // False on wrong owner/context; never deletes foreign GL names.
private:
    bool ownsCurrent() const;
    EGLContext context_=EGL_NO_CONTEXT;
    std::thread::id thread_;
    MediaFrameIdentity identity_;
    GLuint program_=0,vao_=0,fbo_=0,output_=0;
    std::array<GLuint,3> planes_{};
    int width_=0,height_=0;
    uint64_t serial_=0;
    bool validOutput_=false;
    std::shared_ptr<const PlanarVideoFrame> retained_;
};
} // namespace Render
