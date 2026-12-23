#pragma once
#include <cstdint>
#include <cstring>
#include <cstdio>
#include <cmath>
#include <cassert>
#include <vector>
#include <string>
#include <algorithm>
using std::abs;
enum {I2S_MODE_PDM_RX,I2S_DATA_BIT_WIDTH_16BIT,I2S_SLOT_MODE_MONO};
enum {LOW,HIGH,OUTPUT,INPUT_PULLUP,I2S_MODE_STD,I2S_DATA_BIT_WIDTH_32BIT,I2S_SLOT_MODE_STEREO};
int sw=HIGH;uint32_t now=0;
int digitalRead(int){return sw;}
int pins7[49]={};void digitalWrite(int pin,int level){pins7[pin]=level;}
void pinMode(int,int){}
uint32_t millis(){return now;}
void delay(int t){now+=t;}
struct UART {
 char c=0;std::string log;
 void begin(int){}
 void println(const char *p){log+=p;log+="\n";}
 template<typename... T> void printf(const char *p,T... x){char b[120];snprintf(b,sizeof b,p,x...);log+=b;}
 int available(){return c!=0;}
 char read(){char q=c;c=0;return q;}
} Serial;
struct BLE2902{bool enabled=false;bool getNotifications(){return enabled;}};
struct BLEServer;struct BLECharacteristic;
struct esp_ble_gatts_cb_param_t {struct {uint16_t mtu;} mtu;};
struct BLEServerCallbacks {
 virtual void onDisconnect(BLEServer*){}
 virtual void onMtuChanged(BLEServer*,esp_ble_gatts_cb_param_t*){}
 virtual ~BLEServerCallbacks()=default;
};
struct BLECharacteristicCallbacks {virtual void onWrite(BLECharacteristic*){};virtual ~BLECharacteristicCallbacks()=default;};
struct BLECharacteristic{
 enum {PROPERTY_NOTIFY=1,PROPERTY_WRITE=2,PROPERTY_WRITE_NR=4};
 std::vector<uint8_t> data;std::vector<std::vector<uint8_t>> sent;
 BLECharacteristicCallbacks *cb=nullptr;BLE2902 *descriptor=nullptr;
 void addDescriptor(BLE2902* p){descriptor=p;}
 void setValue(uint8_t *b,size_t n){data.assign(b,b+n);}
 uint8_t* getData(){return data.data();}
 size_t getLength(){return data.size();}
 void setCallbacks(BLECharacteristicCallbacks *f){cb=f;}
 void notify(){sent.push_back(data);}
 ~BLECharacteristic(){delete descriptor;delete cb;}
} channels[5];
struct BLEUUID{BLEUUID(const char*){}};
struct Service{
 BLECharacteristic* createCharacteristic(const char* id,int){int i=id[7]-'0';assert(i>=1&&i<=4);return &channels[i];}
 void start(){}
 int getUUID(){return 1;}
} svc;
struct BLEServer {
 BLEServerCallbacks* cb=nullptr;
 void setCallbacks(BLEServerCallbacks* c){cb=c;}
 Service* createService(BLEUUID,int){return &svc;}
 ~BLEServer(){delete cb;}
} serv;
struct Advertising {
 int starts=0;void start(){starts++;}
 void addServiceUUID(int){}
 void setScanResponse(bool){}
} adv;
struct BLEDevice{
 static void init(const char*){}
 static void setMTU(int){}
 static BLEServer* createServer(){return &serv;}
 static Advertising* getAdvertising(){return &adv;}
 static void startAdvertising(){adv.start();}
};
int16_t voiceIn[4800000],voiceOut[960000];
int fault=0,reads=0,writes=0,peak=0;
struct I2SClass {
 bool rx=false,pdm=false;
 void setPinsPdmRx(int clk,int data){assert(clk==7&&data==9);rx=true;pdm=true;}
 void setPins(int b,int w,int out,int in){assert(b==5&&w==6);rx=in==7;assert(rx?out==-1:in==-1&&out==8);}
 bool begin(int,int rate,int,int){assert(rate==16000);return fault!=1;}
 bool end(){return true;}
 size_t readBytes(char* b,size_t n){
  reads++;
  if(pdm){
   assert(rx&&n==320);
   for(int i=0;i<160;++i)((int16_t*)b)[i]=reads>8?voiceIn[(reads-9)*160+i]:0;
   delay(10);return fault==2?0:n;
  }
  assert(rx&&n==1280);int32_t *p=(int32_t*)b;
  for(int i=0;i<320;i+=2){p[i]=(reads>8?int(voiceIn[(reads-9)*160+i/2]):0)*65536;p[i+1]=-2000*65536;}
  delay(10);return fault==2?0:n;
 }
 size_t write(const uint8_t* b,size_t n){
  writes++;assert(!rx&&n==1280);const int32_t* p=(const int32_t*)b;
  for(int i=0;i<320;i+=2){int k=(writes-1)*160+i/2;if(k<960000)voiceOut[k]=p[i]/65536;assert(p[i]==p[i+1]);peak=std::max(peak,abs(p[i]/65536));}
  delay(10);return fault==3?0:n;
 }
};
inline void* ps_calloc(size_t n,size_t z){return calloc(n,z);}
