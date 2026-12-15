#include "planar_gl_probe.h"
#if defined(REMOTEDESK_DEBUG_VNC_MEDIA_PROBE)
#include "planar_yuv_converter.h"
#include "planar_software_decoder.h"
#include "gl_renderer.h"
#include "vnc/vnc_media_probe_fixtures.h"
#include "vnc/vnc_software_probe_goldens.h"
#include <openssl/sha.h>
#include <algorithm>
#include <cmath>
#include <iomanip>
#include <set>
#include <sstream>
namespace {
using namespace Render;
std::atomic<bool> cleanupBlocked{false};
struct EglOwner {
    EGLDisplay display=EGL_NO_DISPLAY;EGLContext context=EGL_NO_CONTEXT;EGLSurface surface=EGL_NO_SURFACE;EGLConfig config=nullptr;
    EGLenum previousApi=EGL_OPENGL_ES_API;bool leased=false,closed=false,clean=true;
    bool close() {
        if(closed)return clean;closed=true;
        if(context!=EGL_NO_CONTEXT&&eglGetCurrentContext()==context)
            clean=eglMakeCurrent(display,EGL_NO_SURFACE,EGL_NO_SURFACE,EGL_NO_CONTEXT)&&clean;
        if(surface!=EGL_NO_SURFACE)clean=eglDestroySurface(display,surface)&&clean;
        if(context!=EGL_NO_CONTEXT)clean=eglDestroyContext(display,context)&&clean;
        clean=eglBindAPI(previousApi)&&clean;
        if(leased){ReleaseSharedEglDisplayLease(display,clean);leased=false;}
        if(!clean)cleanupBlocked=true;
        return clean;
    }
    ~EglOwner(){(void)close();}
    bool init() {
        previousApi=eglQueryAPI();
        if(eglGetCurrentContext()!=EGL_NO_CONTEXT)return false;
        if(!AcquireSharedEglDisplayLease(display))return false;leased=true;
        const EGLint configValues[]={EGL_SURFACE_TYPE,EGL_PBUFFER_BIT,EGL_RENDERABLE_TYPE,EGL_OPENGL_ES3_BIT,
            EGL_RED_SIZE,8,EGL_GREEN_SIZE,8,EGL_BLUE_SIZE,8,EGL_ALPHA_SIZE,8,EGL_NONE};
        EGLint count=0;
        if(!eglChooseConfig(display,configValues,&config,1,&count)||count!=1||!eglBindAPI(EGL_OPENGL_ES_API))return false;
        const EGLint contextValues[]={EGL_CONTEXT_CLIENT_VERSION,3,EGL_NONE};
        const EGLint surfaceValues[]={EGL_WIDTH,1,EGL_HEIGHT,1,EGL_NONE};
        context=eglCreateContext(display,config,EGL_NO_CONTEXT,contextValues);
        if(context==EGL_NO_CONTEXT)return false;surface=eglCreatePbufferSurface(display,config,surfaceValues);
        return surface!=EGL_NO_SURFACE&&eglMakeCurrent(display,surface,surface,context);
    }
};
std::string quote(const std::string& text) {
    std::string out="\"";for(unsigned char c:text){if(c=='"'||c=='\\')out+='\\';out+=c>=32&&c<127?static_cast<char>(c):'?';if(out.size()>200)break;}return out+'"';
}
std::string checkedHash(const PlanarVideoFrame& frame) {
    unsigned char digest[SHA256_DIGEST_LENGTH]{};if(!SHA256(frame.data(),frame.size(),digest))return {};
    std::ostringstream out;out<<std::hex<<std::setfill('0');for(auto byte:digest)out<<std::setw(2)<<static_cast<unsigned>(byte);return out.str();
}
unsigned sample(const PlanarVideoFrame& frame,unsigned plane,size_t x,size_t y) {
    const bool ten=frame.format().bitDepth==10;const auto& p=frame.planes()[plane];
    const auto* bytes=frame.data()+p.offset+y*p.stride+x*(ten?2:1);
    return ten?static_cast<unsigned>(bytes[0])|(static_cast<unsigned>(bytes[1])<<8):bytes[0];
}
std::array<unsigned,3> reference(const PlanarVideoFrame& frame,size_t x,size_t y) {
    const auto& f=frame.format();const unsigned divide=f.chroma==VncMedia::Chroma::Yuv420?2:1;
    const double scale=f.bitDepth==10?4:1,maximum=f.bitDepth==10?1023:255;
    const double yCode=sample(frame,0,x,y),cbCode=sample(frame,1,x/divide,y/divide),crCode=sample(frame,2,x/divide,y/divide);
    const bool limited=f.range==VncMedia::ColorRange::Limited;
    const double luma=(yCode-(limited?16*scale:0))/(limited?219*scale:maximum);
    const double cb=(cbCode-128*scale)/(limited?224*scale:maximum),cr=(crCode-128*scale)/(limited?224*scale:maximum);
    const double kr=f.matrix==VncMedia::ColorMatrix::Bt601?.299:f.matrix==VncMedia::ColorMatrix::Bt709?.2126:.2627;
    const double kb=f.matrix==VncMedia::ColorMatrix::Bt601?.114:f.matrix==VncMedia::ColorMatrix::Bt709?.0722:.0593;
    const double red=luma+2*(1-kr)*cr,blue=luma+2*(1-kb)*cb;
    const double green=(luma-kr*red-kb*blue)/(1-kr-kb);
    const auto quantize=[](double v){return static_cast<unsigned>(std::floor(std::clamp(v,0.0,1.0)*1023.0+.5));};
    return {quantize(red),quantize(green),quantize(blue)};
}
struct Comparison {unsigned maxError=0,badChannels=0;std::array<uint64_t,4> lowBits{};unsigned distinctFirstFour=0;};
Comparison compare(const PlanarVideoFrame& frame,const std::vector<uint32_t>& pixels) {
    Comparison c;std::set<unsigned> values;
    for(int y=0;y<frame.format().height;++y) {
      for(int x=0;x<frame.format().width;++x) {
        const auto ref=reference(frame,x,y);const auto pixel=pixels[static_cast<size_t>(y)*frame.format().width+x];
        for(unsigned channel=0;channel<3;++channel) {
            const unsigned actual=(pixel>>(channel*10))&1023;
            const unsigned error=actual>ref[channel]?actual-ref[channel]:ref[channel]-actual;
            c.maxError=std::max(c.maxError,error);c.badChannels+=error>1;++c.lowBits[actual&3];
        }
        if(y==0&&x<4)values.insert(pixel&1023);
      }
    }
    c.distinctFirstFour=values.size();return c;
}
std::shared_ptr<const PlanarVideoFrame> synthetic(unsigned chroma,unsigned bits,VncMedia::ColorMatrix matrix,
    VncMedia::ColorRange range,bool ramp,std::string& error) {
    PlanarVideoFormat f;f.codec=CodecType::H265;f.width=ramp?4:65;f.height=ramp?2:33;
    f.bitDepth=bits;f.chroma=chroma==420?VncMedia::Chroma::Yuv420:VncMedia::Chroma::Yuv444;
    f.matrix=matrix;f.range=range;f.transfer=VncMedia::Transfer::Bt709;
    const auto layout=chroma==420?(bits==10?PlanarPixelLayout::I42010Le:PlanarPixelLayout::I4208):
        (bits==10?PlanarPixelLayout::I44410Le:PlanarPixelLayout::I4448);
    PlanarImageGeometry g;if(!describePlanarImage(f,layout,g,error))return {};
    std::array<std::vector<uint8_t>,3> storage;std::array<BorrowedVideoPlane,3> planes;
    for(unsigned p=0;p<3;++p) {
        const size_t stride=g.rowBytes[p]+4;storage[p].assign(stride*g.rows[p],0xee);
        const size_t width=g.rowBytes[p]/(bits==10?2:1);
        for(size_t y=0;y<g.rows[p];++y)for(size_t x=0;x<width;++x) {
            const unsigned value=ramp?(p?512:512+x):(x*13+y*29+p*73)%(bits==10?1024:256);
            auto* pixel=storage[p].data()+y*stride+x*(bits==10?2:1);pixel[0]=value&255;if(bits==10)pixel[1]=value>>8;
        }
        planes[p]={storage[p].data(),storage[p].size(),stride};
    }
    VideoMemoryBudget budget(1024U*1024U,1);
    return PlanarVideoFrame::copyPlanes(budget,{{21,1,1},1,1,1,1,1,1},f,layout,planes,{},true,error);
}
std::shared_ptr<const PlanarVideoFrame> decoded(unsigned index,std::string& error) {
    const auto& f=VncMediaProbeFixtures::kFixtures[index];PlanarDecoderConfig c;c.identity={{22,1,1},1,1,1,1,1,1};
    c.format.codec=std::string(f.codec)=="h264"?CodecType::H264:CodecType::H265;c.format.width=128;c.format.height=128;
    c.format.bitDepth=f.bits;c.format.chroma=f.chroma==420?VncMedia::Chroma::Yuv420:VncMedia::Chroma::Yuv444;
    auto d=PlanarSoftwareDecoder::create(c,error);if(!d)return {};
    auto submitted=d->push(f.bytes,f.size,c.identity,{},true);if(submitted.status!=PlanarDecodeStatus::Accepted){error=submitted.error;return {};}
    auto received=d->receive();if(received.status==PlanarDecodeStatus::NeedInput){d->finish();received=d->receive();}
    if(received.status!=PlanarDecodeStatus::Frame){error=received.error;return {};}
    d->close();
    const auto digest=checkedHash(*received.frame);
    if(digest.empty()){error="SOURCE_HASH_FAILED";return {};}
    if(digest!=VncSoftwareProbeGoldens::kGoldens[index].decodedSha256){error="SOURCE_REFERENCE_DIFFERS";return {};}
    return received.frame;
}
std::shared_ptr<const PlanarVideoFrame> retag(const PlanarVideoFrame& source,PlanarVideoFormat format,std::string& error) {
    std::array<BorrowedVideoPlane,3> planes;
    for(unsigned p=0;p<3;++p)planes[p]={source.data()+source.planes()[p].offset,
        source.size()-source.planes()[p].offset,source.planes()[p].stride};
    VideoMemoryBudget budget(1024U*1024U,1);
    return PlanarVideoFrame::copyPlanes(budget,source.identity(),format,source.layout(),planes,source.clock(),true,error);
}
std::vector<GLint> snapshot() {
    std::vector<GLint> result;
    for(auto name:{GL_CURRENT_PROGRAM,GL_VERTEX_ARRAY_BINDING,GL_DRAW_FRAMEBUFFER_BINDING,GL_READ_FRAMEBUFFER_BINDING,
        GL_ACTIVE_TEXTURE,GL_PIXEL_PACK_BUFFER_BINDING,GL_PIXEL_UNPACK_BUFFER_BINDING,GL_TEXTURE_BINDING_2D,
        GL_UNPACK_ALIGNMENT,GL_UNPACK_ROW_LENGTH,GL_UNPACK_SKIP_ROWS,GL_UNPACK_SKIP_PIXELS,
        GL_PACK_ALIGNMENT,GL_PACK_ROW_LENGTH,GL_PACK_SKIP_ROWS,GL_PACK_SKIP_PIXELS}) {
        GLint value=0;glGetIntegerv(name,&value);result.push_back(value);
    }
    GLint viewport[4]{};GLboolean mask[4]{};glGetIntegerv(GL_VIEWPORT,viewport);glGetBooleanv(GL_COLOR_WRITEMASK,mask);
    for(unsigned n=0;n<4;++n){result.push_back(viewport[n]);result.push_back(mask[n]);}
    result.push_back(glIsEnabled(GL_SCISSOR_TEST));result.push_back(glIsEnabled(GL_BLEND));
    GLint active=0;glGetIntegerv(GL_ACTIVE_TEXTURE,&active);
    for(unsigned n=0;n<3;++n) {
        glActiveTexture(GL_TEXTURE0+n);GLint texture=0,sampler=0;
        glGetIntegerv(GL_TEXTURE_BINDING_2D,&texture);glGetIntegerv(GL_SAMPLER_BINDING,&sampler);
        result.push_back(texture);result.push_back(sampler);
    }
    glActiveTexture(active);return result;
}
std::string controls(EglOwner& egl) {
    std::string error;auto frame=synthetic(444,10,VncMedia::ColorMatrix::Bt709,VncMedia::ColorRange::Limited,true,error);
    if(!frame)return "{\"ok\":false,\"error\":\"CONTROL_FRAME\"}";
    bool rejected=true;
    for(unsigned n=0;n<4;++n) {
        auto format=frame->format();
        if(n==0)format.matrix=VncMedia::ColorMatrix::Unknown;
        if(n==1)format.range=VncMedia::ColorRange::Unknown;
        if(n==2)format.transfer=VncMedia::Transfer::Pq;
        if(n==3)format.transfer=VncMedia::Transfer::Hlg;
        auto tagged=retag(*frame,format,error);PlanarYuvConverter denied;
        rejected=rejected&&tagged&&!denied.convert(tagged,tagged->identity()).ok;
    }
    GLuint buffers[2]{},samplers[3]{};glGenBuffers(2,buffers);glGenSamplers(3,samplers);
    glBindBuffer(GL_PIXEL_PACK_BUFFER,buffers[0]);glBufferData(GL_PIXEL_PACK_BUFFER,64,nullptr,GL_STREAM_READ);
    glBindBuffer(GL_PIXEL_UNPACK_BUFFER,buffers[1]);glBufferData(GL_PIXEL_UNPACK_BUFFER,64,nullptr,GL_STREAM_DRAW);
    for(unsigned n=0;n<3;++n){glSamplerParameteri(samplers[n],GL_TEXTURE_MIN_FILTER,GL_LINEAR);glBindSampler(n,samplers[n]);}
    glPixelStorei(GL_PACK_ALIGNMENT,8);glPixelStorei(GL_UNPACK_ALIGNMENT,8);
    glPixelStorei(GL_PACK_ROW_LENGTH,23);glPixelStorei(GL_UNPACK_ROW_LENGTH,19);
    glPixelStorei(GL_PACK_SKIP_ROWS,2);glPixelStorei(GL_UNPACK_SKIP_ROWS,3);
    glPixelStorei(GL_PACK_SKIP_PIXELS,1);glPixelStorei(GL_UNPACK_SKIP_PIXELS,2);
    glEnable(GL_BLEND);glBlendFunc(GL_ZERO,GL_ZERO);glEnable(GL_SCISSOR_TEST);glScissor(0,0,0,0);
    glColorMask(GL_FALSE,GL_FALSE,GL_FALSE,GL_FALSE);glViewport(5,7,11,13);glActiveTexture(GL_TEXTURE5);
    const auto before=snapshot();const bool setup=glGetError()==GL_NO_ERROR;
    PlanarYuvConverter converter;const auto converted=converter.convert(frame,frame->identity());
    std::vector<uint32_t> pixels;const bool read=converter.readback10(pixels,error);
    const bool restored=snapshot()==before&&glGetError()==GL_NO_ERROR;
    const bool numeric=read&&compare(*frame,pixels).badChannels==0;
    auto changed=synthetic(444,10,VncMedia::ColorMatrix::Bt709,VncMedia::ColorRange::Limited,false,error);
    const bool geometryRejected=changed&&!converter.convert(changed,changed->identity()).ok;
    bool wrongContextRejected=false,foreignTextureSurvived=false,alternateCleanup=false;
    const EGLint attrs[]={EGL_CONTEXT_CLIENT_VERSION,3,EGL_NONE},surfaceAttrs[]={EGL_WIDTH,1,EGL_HEIGHT,1,EGL_NONE};
    EGLContext alternate=eglCreateContext(egl.display,egl.config,EGL_NO_CONTEXT,attrs);
    EGLSurface surface=alternate==EGL_NO_CONTEXT?EGL_NO_SURFACE:eglCreatePbufferSurface(egl.display,egl.config,surfaceAttrs);
    if(alternate!=EGL_NO_CONTEXT&&surface!=EGL_NO_SURFACE&&eglMakeCurrent(egl.display,surface,surface,alternate)) {
        GLuint sentinel=0;glGenTextures(1,&sentinel);glBindTexture(GL_TEXTURE_2D,sentinel);
        wrongContextRejected=!converter.reset();foreignTextureSurvived=glIsTexture(sentinel)==GL_TRUE;
        glDeleteTextures(1,&sentinel);
    }
    const bool returned=eglMakeCurrent(egl.display,egl.surface,egl.surface,egl.context);
    const bool surfaceGone=surface==EGL_NO_SURFACE||eglDestroySurface(egl.display,surface);
    const bool contextGone=alternate==EGL_NO_CONTEXT||eglDestroyContext(egl.display,alternate);
    alternateCleanup=returned&&surfaceGone&&contextGone;if(!alternateCleanup)egl.clean=false;
    const bool reset=returned&&converter.reset();
    if(returned){glDeleteBuffers(2,buffers);glDeleteSamplers(3,samplers);alternateCleanup=alternateCleanup&&glGetError()==GL_NO_ERROR;}
    const bool ok=rejected&&setup&&converted.ok&&numeric&&restored&&geometryRejected&&wrongContextRejected&&foreignTextureSurvived&&alternateCleanup&&reset;
    std::ostringstream out;out<<std::boolalpha<<"{\"ok\":"<<ok<<",\"unknownMatrixRangeAndPqHlgRejected\":"<<rejected
        <<",\"stateSetupSucceeded\":"<<setup<<",\"conversionWithHostileState\":"<<converted.ok<<",\"numericReferenceMatched\":"<<numeric
        <<",\"stateRestored\":"<<restored<<",\"unannouncedGeometryRejected\":"<<geometryRejected
        <<",\"wrongContextResetRejected\":"<<wrongContextRejected<<",\"foreignTextureSurvived\":"<<foreignTextureSurvived
        <<",\"alternateContextCleanupSucceeded\":"<<alternateCleanup<<",\"ownerResetSucceeded\":"<<reset<<'}';return out.str();
}
struct ProgramObjects {
    GLuint program=0,vertex=0,fragment=0;
    void close() {
        GLint current=0;glGetIntegerv(GL_CURRENT_PROGRAM,&current);
        if(program&&current==static_cast<GLint>(program))glUseProgram(0);
        if(program&&glIsProgram(program))glDeleteProgram(program);
        if(vertex)glDeleteShader(vertex);if(fragment)glDeleteShader(fragment);
        program=vertex=fragment=0;
    }
    ~ProgramObjects(){close();}
    bool init() {
        const char* v="#version 300 es\nvoid main(){gl_Position=vec4(0.0,0.0,0.0,1.0);}";
        const char* f="#version 300 es\nprecision highp float;out vec4 c;void main(){c=vec4(1.0);}";
        vertex=glCreateShader(GL_VERTEX_SHADER);fragment=glCreateShader(GL_FRAGMENT_SHADER);program=glCreateProgram();
        if(!vertex||!fragment||!program)return false;
        glShaderSource(vertex,1,&v,nullptr);glCompileShader(vertex);glShaderSource(fragment,1,&f,nullptr);glCompileShader(fragment);
        glAttachShader(program,vertex);glAttachShader(program,fragment);glLinkProgram(program);
        GLint linked=0;glGetProgramiv(program,GL_LINK_STATUS,&linked);return linked&&glGetError()==GL_NO_ERROR;
    }
};
std::string programLifecycleControls() {
    std::string error;auto frame=synthetic(444,10,VncMedia::ColorMatrix::Bt709,VncMedia::ColorRange::Limited,true,error);
    if(!frame)return "{\"ok\":false,\"error\":\"CONTROL_FRAME\"}";
    std::ostringstream out;out<<std::boolalpha<<"{\"kind\":\"REAL_DEVICE_GLES_PROGRAM_LIFETIME\",\"cases\":[";
    bool all=true;
    for(unsigned n=0;n<4;++n) {
        if(n)out<<',';
        PlanarYuvConverter converter;const auto initial=converter.convert(frame,frame->identity());
        ProgramObjects p;bool setup=initial.ok&&p.init();
        if(setup) {
            glUseProgram(p.program);
            if(n%2==0)glDeleteProgram(p.program);
            else {
                const char* invalid="#version 300 es\nthis is deliberately invalid GLSL";
                glShaderSource(p.fragment,1,&invalid,nullptr);glCompileShader(p.fragment);glLinkProgram(p.program);
            }
        }
        GLint beforeProgram=0,deleting=0,linked=0;
        glGetIntegerv(GL_CURRENT_PROGRAM,&beforeProgram);
        if(p.program){glGetProgramiv(p.program,GL_DELETE_STATUS,&deleting);glGetProgramiv(p.program,GL_LINK_STATUS,&linked);}
        setup=setup&&beforeProgram==static_cast<GLint>(p.program)&&(n%2==0?deleting!=0:linked==0)&&glGetError()==GL_NO_ERROR;
        const auto before=snapshot();bool rejected=false;
        if(n<2) {
            const auto attempt=converter.convert(frame,frame->identity());
            rejected=!attempt.ok&&attempt.error=="E-PLANAR-GL-CALLER-PROGRAM-NOT-REBINDABLE";
        } else {
            std::vector<uint32_t> pixels={0xdeadbeef};
            rejected=!converter.readback10(pixels,error)&&pixels.empty()&&error=="E-PLANAR-GL-CALLER-PROGRAM-NOT-REBINDABLE";
        }
        const bool stateSame=snapshot()==before;const bool exists=p.program&&glIsProgram(p.program);
        const GLenum postError=glGetError();p.close();const bool reset=converter.reset();const GLenum cleanupError=glGetError();
        const bool ok=setup&&rejected&&stateSame&&exists&&postError==GL_NO_ERROR&&reset&&cleanupError==GL_NO_ERROR;
        all=ok&&all;
        out<<"{\"case\":"<<n<<",\"operation\":"<<quote(n<2?"convert":"readback")
           <<",\"callerState\":"<<quote(n%2==0?"delete_pending":"failed_relink")<<",\"setupSucceeded\":"<<setup
           <<",\"explicitlyRejected\":"<<rejected<<",\"stateUnchanged\":"<<stateSame<<",\"oldProgramExists\":"<<exists
           <<",\"postReturnGlError\":"<<postError<<",\"cleanupGlError\":"<<cleanupError<<",\"ok\":"<<ok<<'}';
    }
    out<<"],\"ok\":"<<all<<'}';return out.str();
}
}
#endif
std::string runPlanarGlColorProbe(const std::atomic<bool>& cancelled) {
#if defined(REMOTEDESK_DEBUG_VNC_MEDIA_PROBE)
    if(cancelled.load())return "{\"schema\":1,\"error\":\"CANCELLED\"}";
    if(cleanupBlocked.load())return "{\"schema\":1,\"error\":\"E-PLANAR-GL-CLEANUP-BLOCKED\"}";
    EglOwner egl;if(!egl.init())return "{\"schema\":1,\"error\":\"E-PLANAR-GL-EGL-OR-BUSY-CONTEXT\"}";
    const auto* version=glGetString(GL_VERSION);
    std::ostringstream out;out<<std::boolalpha<<"{\"schema\":1,\"mode\":\"planar_gles_rgb10\",\"glVersion\":"
        <<quote(version?reinterpret_cast<const char*>(version):"unknown")<<",\"cases\":[";
    for(unsigned index=0;index<33;++index) {
        if(index)out<<',';std::string error;std::shared_ptr<const PlanarVideoFrame> frame;
        if(!cancelled.load()) {
            if(index<8)frame=decoded(index,error);
            else if(index==32)frame=synthetic(444,10,VncMedia::ColorMatrix::Bt709,VncMedia::ColorRange::Limited,true,error);
            else {
                const unsigned n=index-8;const auto matrix=n/8==0?VncMedia::ColorMatrix::Bt601:n/8==1?VncMedia::ColorMatrix::Bt709:VncMedia::ColorMatrix::Bt2020;
                frame=synthetic((n%4)/2?444:420,n%2?10:8,matrix,n%8<4?VncMedia::ColorRange::Limited:VncMedia::ColorRange::Full,false,error);
            }
        } else error="CANCELLED";
        PlanarYuvConverter converter;PlanarGlResult converted;Comparison comparison;bool read=false,staleRejected=false;
        if(frame) {
            auto stale=frame->identity();++stale.display;
            staleRejected=!converter.convert(frame,stale).ok;
            converted=converter.convert(frame,frame->identity());error=converted.error;
            if(converted.ok) {
                std::vector<uint32_t> pixels;read=converter.readback10(pixels,error);
                if(read)comparison=compare(*frame,pixels);
            }
        }
        const bool reset=converter.reset();const bool ok=frame&&converted.ok&&read&&comparison.badChannels==0&&staleRejected&&reset&&
            (index!=32||comparison.distinctFirstFour==4);
        out<<"{\"case\":"<<index<<",\"decodedFixture\":"<<(index<8)<<",\"width\":"<<(frame?frame->format().width:0)
           <<",\"height\":"<<(frame?frame->format().height:0)<<",\"bits\":"<<(frame?static_cast<unsigned>(frame->format().bitDepth):0)
           <<",\"matrix\":"<<(frame?static_cast<unsigned>(frame->format().matrix):0)<<",\"range\":"<<(frame?static_cast<unsigned>(frame->format().range):0)
           <<",\"ok\":"<<ok<<",\"error\":"<<quote(error)<<",\"glError\":"<<converted.glError<<",\"readback10\":"<<read
           <<",\"attachmentBits\":["<<converted.attachmentBits[0]<<','<<converted.attachmentBits[1]<<','<<converted.attachmentBits[2]
           <<"],\"maxChannelErrorLsb10\":"<<comparison.maxError<<",\"channelsOverOneLsb\":"<<comparison.badChannels
           <<",\"lowTwoBitCounts\":["<<comparison.lowBits[0]<<','<<comparison.lowBits[1]<<','<<comparison.lowBits[2]<<','<<comparison.lowBits[3]
           <<"],\"firstFourRedDistinct\":"<<comparison.distinctFirstFour<<",\"staleGenerationRejected\":"<<staleRejected
           <<",\"ownerResetSucceeded\":"<<reset<<",\"texturePayloadBytes\":"<<converted.texturePayloadBytes<<'}';
    }
    out<<"],\"controls\":"<<(cancelled.load()?"{\"ok\":false,\"error\":\"CANCELLED\"}":controls(egl))
       <<",\"programLifecycleControls\":"<<(cancelled.load()?"{\"ok\":false,\"error\":\"CANCELLED\"}":programLifecycleControls())
       <<",\"eglCleanupSucceeded\":"<<egl.close()<<",\"physicalDisplayVerified\":false,\"hdrVerified\":false,"
          "\"colorManagementVerified\":false,\"protocolSelectionChanged\":false}";return out.str();
#else
    (void)cancelled;return "{\"schema\":1,\"error\":\"E-PLANAR-GL-PROBE-DISABLED\"}";
#endif
}
