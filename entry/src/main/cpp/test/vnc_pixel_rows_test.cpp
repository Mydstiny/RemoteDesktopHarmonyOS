#include "test/test_runner.h"
#include "vnc/vnc_pixel_rows.h"
#include <algorithm>
#include <limits>
#include <cstring>
namespace {
using Format=VncRfbProtocol::PixelFormat;
using Bytes=std::vector<uint8_t>;
Bytes oracle(const Format& f,const uint8_t* p,size_t count,bool compact,bool blue) {
 const auto bytes=compact?VncRfbProtocol::compactPixelBytes(f):f.bitsPerPixel/8;Bytes out(count*4);
 for(size_t i=0;i<count;++i) {
  uint32_t value=0;for(size_t n=0;n<bytes;++n)value|=uint32_t(p[i*bytes+n])<<(8*(f.bigEndian?bytes-1-n:n));
  if(compact&&bytes==3&&f.redShift>=8&&f.greenShift>=8&&f.blueShift>=8)value<<=8;
  const uint8_t r=((value>>f.redShift)&f.redMax)*255U/f.redMax;
  const uint8_t g=((value>>f.greenShift)&f.greenMax)*255U/f.greenMax;
  const uint8_t b=((value>>f.blueShift)&f.blueMax)*255U/f.blueMax;
  out[i*4]=blue?b:r;out[i*4+1]=g;out[i*4+2]=blue?r:b;out[i*4+3]=255;
 }return out;
}
std::vector<Format> formats() {
 std::vector<Format> out;Format f;out.push_back(f);f.redShift=24;f.greenShift=16;f.blueShift=8;out.push_back(f);
 f={};f.redShift=0;f.blueShift=16;out.push_back(f);
 f={};f.redShift=0;f.greenShift=16;f.blueShift=24;out.push_back(f);
 f={};f.bitsPerPixel=f.depth=16;f.redMax=f.blueMax=31;f.greenMax=63;f.redShift=11;f.greenShift=5;f.blueShift=0;out.push_back(f);
 std::swap(f.redShift,f.blueShift);out.push_back(f);
 f={};f.bitsPerPixel=f.depth=8;f.redMax=f.greenMax=7;f.blueMax=3;f.redShift=5;f.greenShift=2;f.blueShift=0;out.push_back(f);
 f={};f.depth=30;f.redMax=f.greenMax=f.blueMax=1023;f.redShift=20;f.greenShift=10;f.blueShift=0;out.push_back(f);
 f={};f.bitsPerPixel=f.depth=16;f.redMax=f.greenMax=f.blueMax=15;f.redShift=8;f.greenShift=4;f.blueShift=0;out.push_back(f);
 return out;
}
RDP_TEST_CASE(pixel_rows_match_independent_scalar_for_formats_orders_alignments_and_vector_tails) {
 uint32_t random=19;
 for(auto f:formats())for(bool big:{false,true})for(bool compact:{false,true})for(bool blue:{false,true}) {
  f.bigEndian=big;VncPixels::RowConverter convert(f,compact,blue),scalar(f,compact,blue,false);
  for(size_t count:{1U,2U,15U,16U,17U,31U,32U,63U,64U,65U,127U,128U,8191U,8192U})for(size_t offset=0;offset<16;++offset) {
   const auto bytes=count*convert.bytesPerPixel();Bytes src(bytes+32),dst(count*4+32,0xC7),base=dst;
   for(auto& v:src){random^=random<<13;random^=random>>17;random^=random<<5;v=uint8_t(random);}
   auto expected=oracle(f,src.data()+offset,count,compact,blue);
   RDP_ASSERT(convert.convert(src.data()+offset,bytes,dst.data()+offset,count*4,count));
   RDP_ASSERT(scalar.convert(src.data()+offset,bytes,base.data()+offset,count*4,count));
   RDP_ASSERT(dst==base);RDP_ASSERT(std::equal(expected.begin(),expected.end(),dst.begin()+offset));
   RDP_ASSERT(std::all_of(dst.begin(),dst.begin()+offset,[](auto c){return c==0xC7;}));
   RDP_ASSERT(std::all_of(dst.begin()+offset+count*4,dst.end(),[](auto c){return c==0xC7;}));
  }
 }
}
RDP_TEST_CASE(pixel_rows_reject_bad_sizes_nulls_overlap_and_oversized_count_without_writes) {
 Format f;VncPixels::RowConverter convert(f,false,true);Bytes src(80,0x35),dst(100,0x71),old=dst;
 for(size_t n=0;n<68;++n)RDP_ASSERT(!convert.convert(src.data(),n,dst.data(),dst.size(),17));
 for(size_t n=0;n<68;++n)RDP_ASSERT(!convert.convert(src.data(),src.size(),dst.data(),n,17));
 RDP_ASSERT(!convert.convert(src.data(),80,nullptr,100,17));RDP_ASSERT(!convert.convert(nullptr,80,dst.data(),100,17));
 RDP_ASSERT(!convert.convert(src.data(),80,dst.data(),100,0));
 RDP_ASSERT(!convert.convert(src.data(),80,dst.data(),100,std::numeric_limits<size_t>::max()));RDP_ASSERT(dst==old);
 auto before=src;RDP_ASSERT(!convert.convert(src.data(),80,src.data()+4,76,16));RDP_ASSERT(src==before);
 RDP_ASSERT(!convert.convert(src.data()+4,76,src.data(),80,16));RDP_ASSERT(src==before);
}
RDP_TEST_CASE(pixel_rows_invalid_formats_are_rejected_before_shifts_or_division) {
 for(int kind=0;kind<5;++kind){Format f;if(kind==0)f.trueColor=false;if(kind==1)f.redMax=0;if(kind==2)f.redShift=32;if(kind==3)f.bitsPerPixel=24;if(kind==4)f.bitsPerPixel=0;
  VncPixels::RowConverter convert(f,true,true);Bytes source(64),dest(64,0x73),before=dest;
  RDP_ASSERT(!convert.convert(source.data(),source.size(),dest.data(),dest.size(),8));RDP_ASSERT(dest==before);
 }
}
RDP_TEST_CASE(pixel_rows_vector_tail_reads_and_writes_end_at_exact_allocations) {
 for(auto f:formats())for(bool big:{false,true})for(bool compact:{false,true}) {
  f.bigEndian=big;VncPixels::RowConverter convert(f,compact,true);
  for(size_t count:{1U,15U,16U,17U,31U,32U,33U,63U,64U,65U})for(size_t offset=0;offset<16;++offset) {
   const auto n=count*convert.bytesPerPixel();auto input=std::make_unique<uint8_t[]>(n+offset);
   auto output=std::make_unique<uint8_t[]>(count*4+offset);
   for(size_t i=0;i<n+offset;++i)input[i]=uint8_t(i*53+19);
   std::fill(output.get(),output.get()+count*4+offset,0x74);
   auto expected=oracle(f,input.get()+offset,count,compact,true);
   RDP_ASSERT(convert.convert(input.get()+offset,n,output.get()+offset,count*4,count));
   RDP_ASSERT(std::equal(expected.begin(),expected.end(),output.get()+offset));
   RDP_ASSERT(std::all_of(output.get(),output.get()+offset,[](auto c){return c==0x74;}));
  }
 }
}

} // namespace
