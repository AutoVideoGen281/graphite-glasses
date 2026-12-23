#define GRAPHITE_PICO6 1
#include "Pins.h"
// Graphite A8 bench experiment. Original tap-to-play remains the default.
#ifndef GRAPHITE_BENCH_AUTOPLAY
#define GRAPHITE_BENCH_AUTOPLAY 0
#endif
// Open reply: the phone may start sending the answer before it knows its length. 0 behaves like revision 1.2.1.
#ifndef GRAPHITE_OPEN_REPLY
#define GRAPHITE_OPEN_REPLY 1
#endif
#include <Arduino.h>
#include <BLEDevice.h>
#include <BLEServer.h>
#include <BLE2902.h>
#include <ESP_I2S.h>
#include <atomic>
#include <mutex>
#include "Bench.h"
#include "Wire.h"
#include "Sensor.h"
using namespace a4;
Storage* store4=nullptr;
BLECharacteristic* outbound;
BLE2902* sub4;
std::atomic<int> room{0};
std::atomic<bool> lost{false};
std::mutex guard4;
enum Stage {IDLE,PRESS5,RECORD,UPLOAD,WAITING,ARMED,PLAYING};
Stage stage=IDLE;
bool seen4[SAY],cameraNext=false,listening=false;
uint32_t turn=0,start4=0,ping4=0,imageAt=0;
int count4=0,bytes4=0,imgSeq=0,expected=0,got=0,index4=0,firstGap=0;
g::Button key4;
I2SClass microphone,speaker;
Frame pending;
uint32_t lastPacket=0,photoArm=0;
bool queued=false,requested=false,drain5=false;
#if GRAPHITE_BENCH_AUTOPLAY
bool waitForCappedRelease=false;
#endif
uint32_t first5=0,repair5=0;
int highest5=-1;
// Open reply (protocol/BLUETOOTH.md): pieces arrive before the phone knows the total.
// open5: this reply has no total yet, or had none. hold5: playback ran dry and is refilling.
constexpr int ENDS5=20,REFILL5=40;
bool open5=false,hold5=false;
uint32_t played5=0; // When the last block went to the speaker.
int fetched5=-1; // The highest voice block the phone asked for again.
int32_t pcm5[320];
void light5(bool active){
#ifdef GRAPHITE_PICO6
 pinMode(pin6::LED_N,OUTPUT);digitalWrite(pin6::LED_N,active?LOW:HIGH);
#endif
}
// Estimate how many blocks must be present to cover the remaining download.
// Limit the optimistic playback budget to 9 ms per buffered 10 ms block.
bool canStart5(){
 if(!expected){
  // No total yet: the pieces in hand must cover what a full reply would lack if the rest came 10% slower than they did.
  // Up to 9 ms each, 65 are enough. At 10 ms, as fast as they play, it takes about 5.5 s of sound.
  if(!open5||firstGap<65||highest5+1!=got)return false;
  int64_t lack=int64_t(uint32_t(lastPacket-first5))*11-int64_t(got-1)*100;
  return lack*(SAY-got)<=int64_t(got)*(got-1)*100;
 }
 if(got==expected)return true;
 if(firstGap<65 || highest5+1!=got)return false;
 uint32_t elapsed=lastPacket-first5;
 if(elapsed>120000)return false;
 return uint64_t(elapsed)*(expected-got) <= uint64_t(got-1)*(expected-55)*8;
}
class Link4: public BLEServerCallbacks {
 void onMtuChanged(BLEServer*,esp_ble_gatts_cb_param_t *p) override {room.store(int(p->mtu.mtu)-3);}
 void onDisconnect(BLEServer*) override {room.store(0);lost.store(true);}
};
class Sink4:public BLECharacteristicCallbacks {
 void onWrite(BLECharacteristic* c) override {
  if(c->getLength()!=N||room.load()<N)return;
  Frame f;memcpy(f.b,c->getData(),N);
  std::lock_guard<std::mutex> lock(guard4);
  if(!store4||stage==IDLE||!f.valid(turn))return;
  int k=f.get(6,2),n=f.get(8,2);
  if(f.b[1]==ANSWER){
   // n is 0 in an open reply. Its pieces keep n=0 even after the total is known.
   int limit=n?n:expected?expected:SAY;
   if((stage!=WAITING&&stage!=PLAYING)||(!n&&!GRAPHITE_OPEN_REPLY)||n>SAY||k>=limit||(n&&(expected?n!=expected:open5))||seen4[k]||f.b[12]>88||(f.b[92]&240))return;
   if(!n&&!expected)open5=true;
   if(k>highest5)highest5=k;lastPacket=millis();if(!got)first5=lastPacket;if(n)expected=n;memcpy(store4->packets[k],f.b+10,BODY);seen4[k]=true;++got;
   int end=expected?expected:SAY;
   while(firstGap<end&&seen4[firstGap])++firstGap;
  }else if(f.b[1]==ENDS5){
   if((stage!=WAITING&&stage!=PLAYING)||!open5||expected||!n||n>SAY||n<=highest5)return;
   expected=n;lastPacket=millis();
  }else if(f.b[1]==ABORT4||!queued){pending=f;queued=true;}
 }
};
bool readBlock(int16_t *samples){
#if defined(GRAPHITE_PICO6)
 return microphone.readBytes((char*)samples,320)==320;
#else
 int32_t raw[320];
 if(microphone.readBytes((char*)raw,sizeof raw)!=sizeof raw)return false;
 for(int i=0;i<160;i++)samples[i]=g::pcm(raw[i*2]);
 return true;
#endif
}
bool openMic(){
#if defined(GRAPHITE_PICO6)
 microphone.setPinsPdmRx(pin6::PDM_CLK,pin6::PDM_DATA);
 listening=microphone.begin(I2S_MODE_PDM_RX,g::rate,I2S_DATA_BIT_WIDTH_16BIT,I2S_SLOT_MODE_MONO);
#else
 microphone.setPins(g::clk,g::ws,-1,g::mic);
 listening=microphone.begin(I2S_MODE_STD,g::rate,I2S_DATA_BIT_WIDTH_32BIT,I2S_SLOT_MODE_STEREO);
#endif
 if(!listening)return false;
 int16_t discard[160];
 for(int i=0;i<8;i++)if(!readBlock(discard))return false;
 return true;
}
Frame tx;
bool sending=false;
void emit4(int kind,int k=0,int n=0,const uint8_t* src=nullptr,int len=0){
 tx.make(kind,turn,k,n,src,len);sending=true;
}
// Forget the sound. Only what was used: clearing all 2.5 MB would hold up Bluetooth.
void forget4(){
 if(!store4)return;
 int used=count4>highest5+1?count4:highest5+1;
 memset(store4->packets,0,size_t(used)*BODY);
 memset(store4->photo,0,sizeof store4->photo);
}
void reset4(){
 if(listening){microphone.end();listening=false;}
 if(stage==PLAYING)speaker.end();
 forget4();
 memset(seen4,0,sizeof seen4);
 count4=bytes4=imgSeq=expected=got=index4=firstGap=0;
 light5(false);requested=drain5=false;first5=0;highest5=fetched5=-1;repair5=0;queued=cameraNext=false;pending=Frame{};stage=IDLE;
 open5=hold5=false;
#if GRAPHITE_BENCH_AUTOPLAY
 waitForCappedRelease=false;
#endif
 pinMode(g::play,OUTPUT);digitalWrite(g::play,LOW);
}
// Once the phone has seen any voice data, close a canceled turn explicitly.
// A disconnect is handled separately because its transport has already gone.
void cancelLocal(){
 if(count4 && !lost.load() && room.load()>=N && sub4->getNotifications())emit4(ABORT4);
 reset4();
}
void change4(Stage s){stage=s;start4=millis();ping4=start4-500;}
void sendPhoto(int k){
 int off=k*BODY;
 if(off<bytes4)emit4(IMAGE,k,bytes4,store4->photo+off,bytes4-off>BODY?BODY:bytes4-off);
}
void step4(){
 bool down=digitalRead(g::key)==LOW;
 bool hit=key4.pressed(down,millis());
 if(Serial.available()){
  char c=Serial.read();
  if(c=='x'){cancelLocal();return;}
#if defined(GRAPHITE_PICO6) && !GRAPHITE_BENCH_AUTOPLAY
  if(c=='i'&&stage==IDLE){cameraNext=true;photoArm=millis();light5(true);}
#endif
 }
 if(!store4||room.load()<N||!sub4->getNotifications()||lost.load()){
  if(stage!=IDLE||cameraNext)reset4();
  return;
 }
#if GRAPHITE_BENCH_AUTOPLAY
 // Handle the edge before servicing a simultaneous retransmit request.
 if(hit && stage!=IDLE && stage!=PRESS5 && stage!=RECORD){
  cancelLocal();return;
 }
#endif
 if(queued){
  queued=false;int op=pending.b[1],k=pending.get(6,2);
  if(op==ABORT4){reset4();return;}
  // While recording too: the microphone's buffer holds the next block meanwhile.
  if(stage==RECORD&&op==FETCH&&k<count4){emit4(VOICE,k,0,store4->packets[k],BODY);return;}
  if(stage==UPLOAD){
   if(op==FETCH&&k<count4&&k>fetched5){fetched5=k;start4=millis();}
   if(op==FETCH&&k<count4){emit4(VOICE,k,0,store4->packets[k],BODY);return;}
   if(op==PHOTO&&k*BODY<bytes4){sendPhoto(k);return;}
   if(op==ACCEPT&&k==count4&&pending.get(8,2)==uint32_t(bytes4)){
    forget4();change4(WAITING);
   }
  }
 }
 uint32_t t=millis();
 // A long turn is fine while it moves. Give up when nothing has moved for this long.
 uint32_t since=start4,most=20000;
 if(stage==RECORD)most=ASK*10+5000;
 if(stage==UPLOAD)most=30000;
 if(stage==WAITING){most=90000;if(got){since=lastPacket;most=30000;}}
 if(stage==PLAYING){most=30000;if(int32_t(lastPacket-since)>0)since=lastPacket;if(int32_t(played5-since)>0)since=played5;}
 if(stage!=IDLE&&uint32_t(t-since)>most){cancelLocal();return;}
 if(stage==IDLE){
  if(cameraNext&&uint32_t(t-photoArm)>1800){cameraNext=false;light5(false);}
  if(!hit)return;
  change4(PRESS5);return;
 }
 if(stage==PRESS5){
  if(!key4.stable){
#if defined(GRAPHITE_PICO6) && !GRAPHITE_BENCH_AUTOPLAY
   cameraNext=!cameraNext;photoArm=t;light5(cameraNext);
#endif
   change4(IDLE);return;
  }
  if(uint32_t(t-start4)<210||!down)return;
  if(!++turn)++turn;
  if(!openMic()){reset4();return;}
  change4(RECORD);return;
 }
 if(stage==RECORD){
  if(!key4.stable||count4>=ASK){
   microphone.end();listening=false;
   if(count4<15){cancelLocal();return;}
   if(cameraNext){bytes4=snapshot(store4->photo);cameraNext=false;if(!bytes4){reset4();return;}}
#if GRAPHITE_BENCH_AUTOPLAY
   // At the cap we may upload, but must not speak while PTT is held.
   waitForCappedRelease=key4.stable;
   requested=!waitForCappedRelease;
#endif
   change4(UPLOAD);imageAt=millis()-10;return;
  }
  int16_t samples[160];uint8_t b[88];
  if(!readBlock(samples)){cancelLocal();return;}
  radio::packBlock(1,0,b,samples);
  memcpy(store4->packets[count4],b+5,BODY);
  emit4(VOICE,count4++,0,b+5,BODY);return;
 }
#if GRAPHITE_BENCH_AUTOPLAY

 if(waitForCappedRelease&&!key4.stable){waitForCappedRelease=false;requested=true;}
#else
 if(hit&&(stage==WAITING||stage==UPLOAD)&&!requested){requested=true;hit=false;}
 if(hit&&stage!=ARMED){reset4();return;}
#endif
 if(stage==UPLOAD&&imgSeq*BODY<bytes4){
  if(uint32_t(t-imageAt)>=10){sendPhoto(imgSeq++);imageAt=t;}return;
 }
 if(stage==WAITING&&expected&&got==expected)change4(ARMED);
 if((stage==ARMED&&(hit||requested))||(stage==WAITING&&requested&&canStart5())){
  speaker.setPins(g::clk,g::ws,g::play,-1);
  if(!speaker.begin(I2S_MODE_STD,g::rate,I2S_DATA_BIT_WIDTH_32BIT,I2S_SLOT_MODE_STEREO)){cancelLocal();return;}
  change4(PLAYING);return;
 }
 if(stage==WAITING || (stage==PLAYING&&(!expected||got<expected))){
  // Request only gaps below the observed frontier during transmission.
  if(requested&&firstGap+3<=highest5&&uint32_t(t-repair5)>=80&&uint32_t(t-lastPacket)<140){
   uint8_t gaps[BODY]={};
   for(int j=0;j<BODY*8&&firstGap+j<highest5;j++)
    if(!seen4[firstGap+j])gaps[j/8]|=1u<<(j%8);
   emit4(19,firstGap,expected,gaps,BODY);repair5=t;
  }else if(uint32_t(t-ping4)>=(got?150u:250u)&&(!got||uint32_t(t-lastPacket)>=140)){
   ping4=t;
   if(!got){
    // Bit 0: this board can take an open reply. Bit 1: one of up to 60 s.
    const uint8_t open[1]={GRAPHITE_OPEN_REPLY?3:0};
    emit4(READY,0,0,open,1);
   }else{
    // With no total yet, list only the gaps below the highest piece.
    int end=expected?expected:highest5;
    uint8_t missing[BODY]={};
    for(int j=0;j<BODY*8 && firstGap+j<end;j++)
     if(!seen4[firstGap+j])missing[j/8]|=1u<<(j%8);
    emit4(MISSING,firstGap,expected,missing,BODY);
   }
  }
 }
 if(stage==PLAYING){
  if(expected&&index4>=expected+8){delay(120);emit4(DONE);reset4();return;}
  // Never play unverified or stale samples. Pause at a gap until repaired.
  if(!expected&&index4>=SAY)return;
  if(index4<(expected?expected:SAY)&&!seen4[index4]){hold5=open5;return;}
  // An open reply that ran dry waits for a little sound in hand, so it doesn't stutter.
  if(hold5){
   if(firstGap-index4<REFILL5&&!(expected&&firstGap>=expected))return;
   hold5=false;
  }
  int16_t raw[160]={};
  if(index4<(expected?expected:SAY)){
   uint8_t b[88]={};memcpy(b+5,store4->packets[index4],BODY);radio::decodeBlock(b,raw);
  }
  for(int i=0;i<160;i++)pcm5[2*i]=pcm5[2*i+1]=g::limited(raw[i]);
  drain5=true;played5=t;++index4;return;
 }
 if(stage==WAITING||uint32_t(t-ping4)<250)return;
 ping4=t;
 if(stage==UPLOAD)emit4(ENDQ,count4,bytes4);
 if(stage==ARMED)emit4(TAP,expected);
}
void setup(){
 parkCamera();
 Serial.begin(115200);pinMode(g::key,INPUT_PULLUP);
#ifdef ARDUINO_ARCH_ESP32
 if(ESP.getFlashChipSize()!=8388608u||!psramFound()||ESP.getPsramSize()<4194304u){
  Serial.println("Graphite memory check failed");return;
 }
#endif
 store4=(Storage*)ps_calloc(1,sizeof(Storage));reset4();
 if(!store4){Serial.println("PSRAM unavailable");return;}
 #ifdef ARDUINO_ARCH_ESP32
 turn=esp_random();
#endif
#if GRAPHITE_BENCH_AUTOPLAY
 BLEDevice::init("Graphite A8 Bench");
#else
 BLEDevice::init("Graphite A7");
#endif
 BLEDevice::setMTU(185);
 auto server=BLEDevice::createServer();server->setCallbacks(new Link4());
 auto svc=server->createService(BLEUUID("4fee8400-0622-4841-8d74-58a84ad9ed12"),12);
 outbound=svc->createCharacteristic("4fee8401-0622-4841-8d74-58a84ad9ed12",BLECharacteristic::PROPERTY_NOTIFY);
 sub4=new BLE2902();outbound->addDescriptor(sub4);
 auto sink=svc->createCharacteristic("4fee8402-0622-4841-8d74-58a84ad9ed12",BLECharacteristic::PROPERTY_WRITE|BLECharacteristic::PROPERTY_WRITE_NR);
 sink->setCallbacks(new Sink4());svc->start();
 auto ad=BLEDevice::getAdvertising();ad->addServiceUUID(svc->getUUID());ad->setScanResponse(true);ad->start();
}
void loop(){
 if(!store4){delay(100);return;}
 if(lost.exchange(false)){
  {std::lock_guard<std::mutex> lock(guard4);reset4();}
  BLEDevice::startAdvertising();
 }
 {std::lock_guard<std::mutex> lock(guard4);step4();}
 if(sending){
  if(!lost.load()&&room.load()>=N){outbound->setValue(tx.b,N);outbound->notify();}
  sending=false;tx=Frame{};
 }
 if(drain5){
  // Only this task owns the I2S device. BLE remains able to fill later slots.
  drain5=false;
  bool ok=!lost.load()&&speaker.write((uint8_t*)pcm5,sizeof pcm5)==sizeof pcm5;
  memset(pcm5,0,sizeof pcm5);
  if(!ok){std::lock_guard<std::mutex> lock(guard4);cancelLocal();}
 }else if(stage!=RECORD)delay(1);
}
