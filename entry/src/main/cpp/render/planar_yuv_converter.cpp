#include "planar_yuv_converter.h"
#include <limits>
#include <new>

namespace Render {
namespace {
constexpr const char* vertex=R"GLSL(#version 300 es
const vec2 p[3]=vec2[3](vec2(-1.0,-1.0),vec2(3.0,-1.0),vec2(-1.0,3.0));
void main(){gl_Position=vec4(p[gl_VertexID],0.0,1.0);}
)GLSL";
constexpr const char* fragment=R"GLSL(#version 300 es
precision highp float;
precision highp int;
uniform highp usampler2D uY;
uniform highp usampler2D uU;
uniform highp usampler2D uV;
uniform int uSub;
uniform vec4 uScale; // Y offset/multiplier, C offset/multiplier
uniform vec4 uMatrix; // Rcr, Gcb, Gcr, Bcb
layout(location=0) out vec4 color;
void main(){
    ivec2 p=ivec2(gl_FragCoord.xy);
    float y=(float(texelFetch(uY,p,0).r)-uScale.x)*uScale.y;
    float u=(float(texelFetch(uU,p/uSub,0).r)-uScale.z)*uScale.w;
    float v=(float(texelFetch(uV,p/uSub,0).r)-uScale.z)*uScale.w;
    color=vec4(clamp(vec3(y+uMatrix.x*v,y+uMatrix.y*u+uMatrix.z*v,y+uMatrix.w*u),0.0,1.0),1.0);
}
)GLSL";
constexpr std::array<GLenum,9> toggles={GL_BLEND,GL_DITHER,GL_SCISSOR_TEST,GL_DEPTH_TEST,GL_STENCIL_TEST,
    GL_CULL_FACE,GL_RASTERIZER_DISCARD,GL_SAMPLE_ALPHA_TO_COVERAGE,GL_SAMPLE_COVERAGE};
bool callerProgramRebindable() {
    GLint program=0;glGetIntegerv(GL_CURRENT_PROGRAM,&program);
    if(!program)return true;
    GLint deleting=0,linked=0;glGetProgramiv(program,GL_DELETE_STATUS,&deleting);glGetProgramiv(program,GL_LINK_STATUS,&linked);
    // A current executable can outlive deletion/failed relinking. Switching
    // away would irreversibly retire it, so GLuint alone cannot restore it.
    return !deleting&&linked;
}
struct State {
    GLint program=0,vao=0,draw=0,read=0,active=0,pack=0,unpack=0;
    GLint viewport[4]{};GLboolean mask[4]{};
    std::array<GLint,3> textures{},samplers{};
    std::array<GLboolean,toggles.size()> enabled{};
    const std::array<GLenum,8> pixelNames={GL_UNPACK_ALIGNMENT,GL_UNPACK_ROW_LENGTH,GL_UNPACK_SKIP_ROWS,
        GL_UNPACK_SKIP_PIXELS,GL_PACK_ALIGNMENT,GL_PACK_ROW_LENGTH,GL_PACK_SKIP_ROWS,GL_PACK_SKIP_PIXELS};
    std::array<GLint,8> pixelValues{};
    State() {
        glGetIntegerv(GL_CURRENT_PROGRAM,&program);glGetIntegerv(GL_VERTEX_ARRAY_BINDING,&vao);
        glGetIntegerv(GL_DRAW_FRAMEBUFFER_BINDING,&draw);glGetIntegerv(GL_READ_FRAMEBUFFER_BINDING,&read);
        glGetIntegerv(GL_ACTIVE_TEXTURE,&active);glGetIntegerv(GL_PIXEL_PACK_BUFFER_BINDING,&pack);
        glGetIntegerv(GL_PIXEL_UNPACK_BUFFER_BINDING,&unpack);glGetIntegerv(GL_VIEWPORT,viewport);
        glGetBooleanv(GL_COLOR_WRITEMASK,mask);
        for(unsigned i=0;i<3;++i) {
            glActiveTexture(GL_TEXTURE0+i);glGetIntegerv(GL_TEXTURE_BINDING_2D,&textures[i]);
            glGetIntegerv(GL_SAMPLER_BINDING,&samplers[i]);glBindSampler(i,0);
        }
        for(unsigned i=0;i<toggles.size();++i){enabled[i]=glIsEnabled(toggles[i]);glDisable(toggles[i]);}
        for(unsigned i=0;i<pixelNames.size();++i) {
            glGetIntegerv(pixelNames[i],&pixelValues[i]);
            glPixelStorei(pixelNames[i],pixelNames[i]==GL_UNPACK_ALIGNMENT?1:pixelNames[i]==GL_PACK_ALIGNMENT?4:0);
        }
        glBindBuffer(GL_PIXEL_PACK_BUFFER,0);glBindBuffer(GL_PIXEL_UNPACK_BUFFER,0);
        glColorMask(GL_TRUE,GL_TRUE,GL_TRUE,GL_TRUE);
    }
    ~State() {
        GLint current=0;glGetIntegerv(GL_CURRENT_PROGRAM,&current);
        if(current!=program)glUseProgram(program);
        glBindVertexArray(vao);glBindFramebuffer(GL_DRAW_FRAMEBUFFER,draw);
        glBindFramebuffer(GL_READ_FRAMEBUFFER,read);glViewport(viewport[0],viewport[1],viewport[2],viewport[3]);
        glColorMask(mask[0],mask[1],mask[2],mask[3]);
        for(unsigned i=0;i<toggles.size();++i){if(enabled[i])glEnable(toggles[i]);else glDisable(toggles[i]);}
        for(unsigned i=0;i<3;++i){glActiveTexture(GL_TEXTURE0+i);glBindTexture(GL_TEXTURE_2D,textures[i]);glBindSampler(i,samplers[i]);}
        glActiveTexture(active);glBindBuffer(GL_PIXEL_PACK_BUFFER,pack);glBindBuffer(GL_PIXEL_UNPACK_BUFFER,unpack);
        for(unsigned i=0;i<pixelNames.size();++i)glPixelStorei(pixelNames[i],pixelValues[i]);
    }
};
GLuint shader(GLenum type,const char* source) {
    const GLuint object=glCreateShader(type);if(!object)return 0;
    glShaderSource(object,1,&source,nullptr);glCompileShader(object);GLint ok=0;
    glGetShaderiv(object,GL_COMPILE_STATUS,&ok);if(!ok){glDeleteShader(object);return 0;}return object;
}
GLuint makeProgram() {
    const GLuint v=shader(GL_VERTEX_SHADER,vertex),f=shader(GL_FRAGMENT_SHADER,fragment);
    if(!v||!f){if(v)glDeleteShader(v);if(f)glDeleteShader(f);return 0;}
    const GLuint p=glCreateProgram();
    if(p){glAttachShader(p,v);glAttachShader(p,f);glLinkProgram(p);}
    glDeleteShader(v);glDeleteShader(f);if(!p)return 0;
    GLint ok=0;glGetProgramiv(p,GL_LINK_STATUS,&ok);if(!ok){glDeleteProgram(p);return 0;}return p;
}
void texture(GLuint name,GLint internal,int width,int height,GLenum format,GLenum type,const void* data) {
    glBindTexture(GL_TEXTURE_2D,name);glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MIN_FILTER,GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_MAG_FILTER,GL_NEAREST);
    glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_S,GL_CLAMP_TO_EDGE);glTexParameteri(GL_TEXTURE_2D,GL_TEXTURE_WRAP_T,GL_CLAMP_TO_EDGE);
    glTexImage2D(GL_TEXTURE_2D,0,internal,width,height,0,format,type,data);
}
}
bool PlanarYuvConverter::ownsCurrent() const {
    return context_!=EGL_NO_CONTEXT&&thread_==std::this_thread::get_id()&&eglGetCurrentContext()==context_;
}
PlanarYuvConverter::~PlanarYuvConverter(){(void)reset();}
bool PlanarYuvConverter::reset() {
    retained_.reset();validOutput_=false;
    if(context_==EGL_NO_CONTEXT)return true;
    if(context_!=EGL_NO_CONTEXT&&!ownsCurrent())return false;
    if(program_)glDeleteProgram(program_);if(vao_)glDeleteVertexArrays(1,&vao_);
    if(fbo_)glDeleteFramebuffers(1,&fbo_);if(output_)glDeleteTextures(1,&output_);
    glDeleteTextures(3,planes_.data());program_=vao_=fbo_=output_=0;planes_={};
    width_=height_=0;context_=EGL_NO_CONTEXT;identity_={};return true;
}
PlanarGlResult PlanarYuvConverter::convert(std::shared_ptr<const PlanarVideoFrame> frame,const MediaFrameIdentity& current) {
    PlanarGlResult r;
    if(!frame||!current.valid()||!frame->identity().matches(current)||
       (context_!=EGL_NO_CONTEXT&&(!ownsCurrent()||!identity_.matches(current)))) {
        r.error="E-PLANAR-GL-OWNER-OR-GENERATION";return r;
    }
    if(eglGetCurrentContext()==EGL_NO_CONTEXT){r.error="E-PLANAR-GL-NO-CONTEXT";return r;}
    const auto& format=frame->format();PlanarImageGeometry geometry;
    if(!describePlanarImage(format,frame->layout(),geometry,r.error))return r;
    // This probe converter samples three separate planes; P010 goes through the renderer's planar path.
    if(frame->layout()==PlanarPixelLayout::P010){r.error="E-PLANAR-GL-LAYOUT-UNAVAILABLE";return r;}
    if(format.range==VncMedia::ColorRange::Unknown||format.transfer==VncMedia::Transfer::Pq||format.transfer==VncMedia::Transfer::Hlg) {
        r.error="E-PLANAR-GL-RANGE-OR-HDR-UNAVAILABLE";return r;
    }
    double kr=0,kb=0;
    switch(format.matrix) {
        case VncMedia::ColorMatrix::Bt601:kr=.299;kb=.114;break;
        case VncMedia::ColorMatrix::Bt709:kr=.2126;kb=.0722;break;
        case VncMedia::ColorMatrix::Bt2020:kr=.2627;kb=.0593;break;
        default:r.error="E-PLANAR-GL-MATRIX-UNAVAILABLE";return r;
    }
    if((width_&&(format.width!=width_||format.height!=height_))||
       static_cast<uint64_t>(format.width)*format.height>8U*1024U*1024U) {
        r.error="E-PLANAR-GL-GEOMETRY";return r;
    }
    const size_t outputBytes=static_cast<size_t>(format.width)*format.height*4;
    if(geometry.bytes>96U*1024U*1024U-outputBytes){r.error="E-PLANAR-GL-TEXTURE-BUDGET";return r;}
    r.texturePayloadBytes=geometry.bytes+outputBytes;
    r.glError=glGetError();if(r.glError!=GL_NO_ERROR){r.error="E-PLANAR-GL-PREEXISTING-ERROR";return r;}
    if(!callerProgramRebindable()){r.error="E-PLANAR-GL-CALLER-PROGRAM-NOT-REBINDABLE";return r;}
    GLboolean feedback=GL_FALSE;glGetBooleanv(GL_TRANSFORM_FEEDBACK_ACTIVE,&feedback);
    if(feedback){r.error="E-PLANAR-GL-FEEDBACK-ACTIVE";return r;}
    GLint maxTexture=0;glGetIntegerv(GL_MAX_TEXTURE_SIZE,&maxTexture);
    if(format.width>maxTexture||format.height>maxTexture){r.error="E-PLANAR-GL-TEXTURE-LIMIT";return r;}
    if(serial_==std::numeric_limits<uint64_t>::max()){r.error="E-PLANAR-GL-SERIAL-EXHAUSTED";return r;}
    State restore;
    if(context_==EGL_NO_CONTEXT){context_=eglGetCurrentContext();thread_=std::this_thread::get_id();identity_=current;}
    validOutput_=false;retained_.reset();
    if(!program_)program_=makeProgram();if(!vao_)glGenVertexArrays(1,&vao_);
    if(!fbo_)glGenFramebuffers(1,&fbo_);if(!output_)glGenTextures(1,&output_);
    if(!planes_[0])glGenTextures(3,planes_.data());
    if(!program_||!vao_||!fbo_||!output_||!planes_[0]||!planes_[1]||!planes_[2]) {
        r.error="E-PLANAR-GL-OBJECTS";return r;
    }
    glActiveTexture(GL_TEXTURE0);texture(output_,GL_RGB10_A2,format.width,format.height,GL_RGBA,GL_UNSIGNED_INT_2_10_10_10_REV,nullptr);
    glBindFramebuffer(GL_FRAMEBUFFER,fbo_);glFramebufferTexture2D(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,GL_TEXTURE_2D,output_,0);
    const GLenum draw=GL_COLOR_ATTACHMENT0;glDrawBuffers(1,&draw);glReadBuffer(GL_COLOR_ATTACHMENT0);
    if(glCheckFramebufferStatus(GL_FRAMEBUFFER)!=GL_FRAMEBUFFER_COMPLETE){r.error="E-PLANAR-GL-FRAMEBUFFER";return r;}
    const std::array<GLenum,3> sizes={GL_FRAMEBUFFER_ATTACHMENT_RED_SIZE,GL_FRAMEBUFFER_ATTACHMENT_GREEN_SIZE,GL_FRAMEBUFFER_ATTACHMENT_BLUE_SIZE};
    for(unsigned p=0;p<3;++p)glGetFramebufferAttachmentParameteriv(GL_FRAMEBUFFER,GL_COLOR_ATTACHMENT0,sizes[p],&r.attachmentBits[p]);
    for(auto bits:r.attachmentBits)if(bits<10){r.error="E-PLANAR-GL-PRECISION";return r;}
    const bool ten=format.bitDepth==10;const int sub=format.chroma==VncMedia::Chroma::Yuv420?2:1;
    for(unsigned p=0;p<3;++p) {
        glActiveTexture(GL_TEXTURE0+p);const auto& plane=frame->planes()[p];
        texture(planes_[p],ten?GL_R16UI:GL_R8UI,geometry.rowBytes[p]/(ten?2:1),geometry.rows[p],
                GL_RED_INTEGER,ten?GL_UNSIGNED_SHORT:GL_UNSIGNED_BYTE,frame->data()+plane.offset);
    }
    glUseProgram(program_);glBindVertexArray(vao_);glViewport(0,0,format.width,format.height);
    glUniform1i(glGetUniformLocation(program_,"uY"),0);glUniform1i(glGetUniformLocation(program_,"uU"),1);
    glUniform1i(glGetUniformLocation(program_,"uV"),2);glUniform1i(glGetUniformLocation(program_,"uSub"),sub);
    const float scale=ten?4.0f:1.0f,maximum=ten?1023.0f:255.0f;
    const bool limited=format.range==VncMedia::ColorRange::Limited;
    glUniform4f(glGetUniformLocation(program_,"uScale"),limited?16*scale:0,
        limited?1/(219*scale):1/maximum,128*scale,limited?1/(224*scale):1/maximum);
    const double kg=1-kr-kb;
    glUniform4f(glGetUniformLocation(program_,"uMatrix"),2*(1-kr),-2*kb*(1-kb)/kg,-2*kr*(1-kr)/kg,2*(1-kb));
    glDrawArrays(GL_TRIANGLES,0,3);r.glError=glGetError();
    if(r.glError!=GL_NO_ERROR){r.error="E-PLANAR-GL-CONVERSION";return r;}
    width_=format.width;height_=format.height;validOutput_=true;retained_=std::move(frame);
    r.ok=true;r.texture=output_;r.serial=++serial_;r.identity=current;r.sourceFormat=retained_->format();return r;
}
bool PlanarYuvConverter::readback10(std::vector<uint32_t>& rgba,std::string& error) {
    error.clear();rgba.clear();
    if(!ownsCurrent()||!validOutput_){error="E-PLANAR-GL-NO-OUTPUT";return false;}
    if(!callerProgramRebindable()){error="E-PLANAR-GL-CALLER-PROGRAM-NOT-REBINDABLE";return false;}
    State restore;
    try{rgba.resize(static_cast<size_t>(width_)*height_);}catch(const std::bad_alloc&){error="E-PLANAR-GL-READBACK-ALLOCATION";return false;}
    glBindFramebuffer(GL_READ_FRAMEBUFFER,fbo_);glReadBuffer(GL_COLOR_ATTACHMENT0);
    glReadPixels(0,0,width_,height_,GL_RGBA,GL_UNSIGNED_INT_2_10_10_10_REV,rgba.data());
    if(glGetError()!=GL_NO_ERROR){rgba.clear();error="E-PLANAR-GL-READBACK";return false;}return true;
}
} // namespace Render
