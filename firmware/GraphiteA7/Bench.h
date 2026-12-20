#pragma once
#include <stdint.h>
namespace g {
constexpr int key=pin6::KEY, clk=pin6::BCLK, ws=pin6::LRCLK, play=pin6::AMP_DIN, rate=16000;
struct Button {
 bool raw=false, stable=false;
 uint32_t since=0;
 bool pressed(bool v,uint32_t now){
  if(raw!=v){raw=v;since=now;}
  if(stable==raw || uint32_t(now-since)<35)return false;
  stable=raw;
  return stable;
 }
};
inline void frame(uint32_t n,uint8_t (&b)[6]){
 b[0]=b[1]=1;
 for(int i=0;i<4;++i)b[i+2]=uint8_t(n>>(8*i));
}
inline int16_t pcm(int32_t word){return int16_t(uint32_t(word)>>16);}
inline int32_t limited(int sample){
 if(sample>2048)sample=2048;
 if(sample< -2048)sample=-2048;
 return sample*65536;
}
}
