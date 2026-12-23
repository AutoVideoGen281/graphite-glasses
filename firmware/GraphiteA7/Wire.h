#pragma once
#include "Codec.h"
namespace a4 {
// The longest question and answer, in pieces of 10 ms: 5 minutes and 60 s.
// One after the other they use the same 2.5 MB of PSRAM.
// Without the open reply this is revision 1.2.1, with its 8 s and 12 s.
#if defined(GRAPHITE_OPEN_REPLY) && !GRAPHITE_OPEN_REPLY
constexpr int ASK=800, SAY=1200;
#else
constexpr int ASK=30000, SAY=6000;
#endif
constexpr int BODY=83, N=97;
enum Kind {VOICE=1, IMAGE=2, ANSWER=3, ENDQ=10, FETCH=11, PHOTO=12, ACCEPT=13, READY=14, MISSING=15, TAP=16, DONE=17, ABORT4=18};
struct Frame {
 uint8_t b[N]{};
 void put(int i,uint32_t v,int n){for(int j=0;j<n;j++)b[i+j]=uint8_t(v>>(8*j));}
 uint32_t get(int i,int n)const{uint32_t v=0;for(int j=0;j<n;j++)v|=uint32_t(b[i+j])<<(8*j);return v;}
 void make(int type,uint32_t id,int seq,int total,const uint8_t* src=nullptr,int len=0){
  memset(b,0,N);b[0]=4;b[1]=type;put(2,id,4);put(6,seq,2);put(8,total,2);
  if(src&&len>0&&len<=BODY)memcpy(b+10,src,len);
  put(93,radio::checksum(b,93),4);
 }
 bool valid(uint32_t id)const{return b[0]==4&&get(2,4)==id&&get(93,4)==radio::checksum(b,93);}
};
struct Storage {uint8_t packets[ASK>SAY?ASK:SAY][BODY];uint8_t photo[8192];};
}
