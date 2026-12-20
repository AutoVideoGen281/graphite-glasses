#pragma once
#include <stdint.h>
#include <string.h>
#include <math.h>
#include <stdlib.h>
namespace radio {
const int stepTable[]={7,8,9,10,11,12,13,14,16,17,19,21,23,25,28,31,34,37,41,45,50,55,60,66,73,80,88,97,107,118,130,143,157,173,190,209,230,253,279,307,337,371,408,449,494,544,598,658,724,796,876,963,1060,1166,1282,1411,1552,1707,1878,2066,2272,2499,2749,3024,3327,3660,4026,4428,4871,5358,5894,6484,7132,7845,8630,9493,10442,11487,12635,13899,15289,16818,18500,20350,22385,24623,27086,29794,32767};
const int adjust[]={-1,-1,-1,-1,2,4,6,8};
int bound(int v,int lo,int hi){return v<lo?lo:v>hi?hi:v;}
int testSample(int n){
 double t=n/16000.0;
 double gain=bound(n,0,160)*bound(15999-n,0,160)/25600.0;
 return int(gain*4000*sin(6.283185307179586*(300*t+300*t*t)));
}
void packBlock(uint16_t id,uint8_t seq,uint8_t *b,const int16_t *pcm=nullptr){
 int n=seq*160,p=pcm?pcm[0]:testSample(n),idx=0;
 int initial=abs((pcm?pcm[1]:testSample(n+1))-p);
 while(idx<88 && stepTable[idx]<initial)idx++;
 memset(b,0,88);
 b[0]=1;b[1]=2;b[2]=id;b[3]=id>>8;b[4]=seq;
 b[5]=uint8_t(p);b[6]=uint16_t(p)>>8;b[7]=idx;
 for(int j=1;j<160;j++){
  int delta=(pcm?pcm[j]:testSample(n+j))-p,c=delta<0?8:0;
  int rem=abs(delta),s=stepTable[idx],q=s>>3;
  for(int k=4;k;k>>=1,s>>=1)if(rem>=s){rem-=s;q+=s;c|=k;}
  p=bound(p+((c&8)?-q:q),-32768,32767);
  idx=bound(idx+adjust[c&7],0,88);
  b[8+((j-1)>>1)] |= uint8_t(c<<((j%2)?0:4));
 }
}
}
namespace radio {
inline bool valid(const uint8_t *b,size_t n){
 return n==88 && b[0]==1 && b[1]==2 && b[4]<100 && b[7]<=88 && !(b[87]&240);
}
inline void decodeBlock(const uint8_t *b,int16_t *out){
 int p=int16_t(b[5]|b[6]<<8), idx=b[7];out[0]=p;
 for(int k=1;k<160;k++){
  int code=(b[8+(k-1)/2]>>((k&1)?0:4))&15;
  int s=stepTable[idx],d=(s>>3)+((code&4)?s:0)+((code&2)?s>>1:0)+((code&1)?s>>2:0);
  p=bound(p+(code<8?d:-d),-32768,32767);
  idx=bound(idx+adjust[code&7],0,88);out[k]=p;
 }
}
struct Reply {
 uint16_t id=0;uint8_t n=0;bool armed=false;uint32_t start=0;
 void arm(uint32_t now){n=0;armed=true;start=now;}
 void clear(){n=0;armed=false;}
 bool expired(uint32_t now)const{return armed && uint32_t(now-start)>=15000;}
 bool accept(const uint8_t *b,size_t len,uint32_t now,int16_t *buf){
  if(!armed||expired(now)||!valid(b,len)||b[4]!=n)return false;
  uint16_t v=uint16_t(b[2]|(b[3]<<8));
  if(n==0)id=v;
  if(v!=id)return false;
  decodeBlock(b,buf+160*n);
  if(++n==100)armed=false;
  return true;
 }
};
inline uint32_t checksum(const uint8_t* p,size_t n){
 uint32_t crc=0xffffffffu;
 while(n--){
  crc^=*p++;
  for(int j=0;j<8;j++)crc=(crc>>1)^((crc&1)?0xedb88320u:0);
 }
 return ~crc;
}
inline size_t imageFrame(const uint8_t* src,size_t n,uint16_t id,uint8_t seq,uint32_t crc,uint8_t* b){
 size_t off=76U*seq;
 if(n>8192||off>=n)return 0;
 size_t count=n-off>76?76:n-off;
 b[0]=1;b[1]=3;b[2]=id;b[3]=id>>8;b[4]=seq;b[5]=(n+75)/76;b[6]=n;b[7]=n>>8;
 for(int i=0;i<4;i++)b[8+i]=crc>>(8*i);
 memcpy(b+12,src+off,count);return count+12;
}
}
