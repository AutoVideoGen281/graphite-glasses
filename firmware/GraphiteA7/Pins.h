#pragma once
namespace pin6 {
constexpr int KEY = 4;
constexpr int BCLK = 5;
constexpr int LRCLK = 6;
constexpr int AMP_DIN = 8;
constexpr int PDM_CLK = 7;
constexpr int PDM_DATA = 9;
constexpr int LED_N = 21;
constexpr int SDA = 1;
constexpr int SCL = 2;
constexpr int XCLK = 10;
constexpr int PCLK = 13;
constexpr int VSYNC = 38;
constexpr int HREF = 47;
constexpr int D0 = 15;
constexpr int D1 = 17;
constexpr int D2 = 18;
constexpr int D3 = 16;
constexpr int D4 = 14;
constexpr int D5 = 12;
constexpr int D6 = 11;
constexpr int D7 = 48;
constexpr int PWDN = 41;
constexpr int RESET_N = 42;
constexpr int used[]={KEY,BCLK,LRCLK,AMP_DIN,PDM_CLK,PDM_DATA,LED_N,SDA,SCL,XCLK,PCLK,VSYNC,HREF,D0,D1,D2,D3,D4,D5,D6,D7,PWDN,RESET_N};
constexpr bool valid(){
 for(unsigned i=0;i<sizeof(used)/sizeof(int);++i){
  int x=used[i];
  if(!(x==1||x==2||(x>=4&&x<=18)||x==21||x==38||x==41||x==42||x==47||x==48))return false;
  for(unsigned j=0;j<i;++j)if(used[j]==x)return false;
 }
 return true;
}
static_assert(valid(),"A6 pin conflict or reserved GPIO");
}
