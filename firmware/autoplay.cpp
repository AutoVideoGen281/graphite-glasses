#define GRAPHITE_BENCH_AUTOPLAY 1
#define main legacyMain
#include "harness.cpp"
#undef main

static Frame packet(int kind,int k,int n,uint32_t id){
 uint8_t b[BODY]={};b[0]=1;
 Frame f;f.make(kind,id,k,n,b,BODY);return f;
}
static void deliver(Frame f){
 auto &ch=channels[2];ch.data.assign(f.b,f.b+N);ch.cb->onWrite(&ch);
}
static void fresh(){
 reset4();sw=HIGH;spin(55);writes=0;reads=0;sent.clear();
 link4(185);
}
static void record(bool release=true){
 sw=LOW;spin(290);assert(stage==RECORD&&count4>=15);
 if(release){sw=HIGH;spin(50);assert(stage==UPLOAD&&requested);}
}
static void commit(){
 Frame f; f.make(ACCEPT,turn,count4,bytes4);inject(f);assert(stage==WAITING);
}
int main(){
 setup();fresh();
 sw=LOW;spin(95);sw=HIGH;spin(55);
 assert(!cameraNext&&!reads);
 Serial.c='i';loop();assert(!cameraNext);
 puts("PASS voice-only bench mode cannot arm camera by tap or serial");
 record();commit();
 // Last frame first, duplicate, stale turn, and gap: no premature playback.
 inject(packet(ANSWER,2,3,turn));inject(packet(ANSWER,2,3,turn));
 inject(packet(ANSWER,0,3,turn-1));
 assert(got==1&&!writes&&stage==WAITING);
 inject(packet(ANSWER,0,3,turn));assert(got==2&&!writes);
 inject(packet(ANSWER,1,3,turn));spin(45);
 assert(writes==11);wipe();
 puts("PASS one release, no second tap, stale and duplicate frames ignored");

 fresh();sw=LOW;spin(252);assert(stage==RECORD&&count4<15);sw=HIGH;spin(50);wipe();
 assert(writes==0&&!requested);
 puts("PASS short recording never starts playback");

 fresh();record(false);spin(1200);assert(count4==ASK&&stage==UPLOAD&&!requested);
 commit();inject(packet(ANSWER,0,1,turn));spin(50);
 assert(stage==ARMED&&!writes&&!requested);
 sw=HIGH;spin(60);assert(writes==9);wipe();
 puts("PASS at recording cap, wait for actual release");

 fresh();record();commit();
 // Make the debounced cancel edge mature the same iteration as the final frame.
 sw=LOW;loop();delay(35);deliver(packet(ANSWER,0,1,turn));loop();
 assert(!writes&&!requested);wipe();
 puts("PASS cancel wins over final-frame playback");

 fresh();record();commit();auto old=turn;
 serv.cb->onDisconnect(&serv);loop();link4(185);
 deliver(packet(ANSWER,0,1,old));loop();
 assert(!writes&&!requested);wipe();
 puts("PASS disconnect wipes pending reply; late frame stays silent");

 fresh();record();commit();delay(91000);loop();assert(!requested&&!writes);wipe();
 puts("PASS timeout clears playback intent");

 fresh();record();commit();inject(packet(ANSWER,0,1,turn));assert(stage==PLAYING);
 sw=LOW;loop();delay(35);int before=writes;loop();
 assert(writes==before&&!requested);wipe();
 puts("PASS new press stops further speaker writes during playback");
}
