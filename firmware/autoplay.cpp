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

 fresh();record(false);spin(ASK+400);assert(count4==ASK&&stage==UPLOAD&&!requested);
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

 // Open reply: pieces with n=0, then type 20 with the total.
 auto ends=[](int n){Frame e;e.make(ENDS5,turn,0,n);return e;};
 fresh();record();commit();sent.clear();spin(300);
 bool says=false;for(auto &p:sent)if(p[1]==READY&&p[10]==3)says=true;
 assert(says);sent.clear();
 for(int k=0;k<64;k++)inject(packet(ANSWER,k,0,turn));
 assert(stage==WAITING&&open5&&!expected);
 inject(packet(ANSWER,64,0,turn));assert(stage==PLAYING&&!expected);
 for(int k=65;k<150;k++)inject(packet(ANSWER,k,0,turn));
 inject(packet(ANSWER,150,151,turn));assert(got==150);
 inject(ends(0));inject(ends(149));inject(ends(SAY+1));assert(!expected);
 inject(ends(150));assert(expected==150);
 for(int i=0;i<400&&stage!=IDLE;i++)loop();
 assert(stage==IDLE&&writes==158);wipe();
 puts("PASS open reply starts before its total is known and plays every piece");

 fresh();record();commit();
 for(int k=0;k<100;k++){delay(12);inject(packet(ANSWER,k,0,turn));}
 assert(stage==WAITING);
 inject(ends(100));
 for(int i=0;i<400&&stage!=IDLE;i++)loop();
 assert(stage==IDLE&&writes==108);wipe();
 puts("PASS open reply arriving slower than it plays waits for its total");

 fresh();record();commit();
 for(int k=0;k<70;k++)inject(packet(ANSWER,k,0,turn));
 assert(stage==PLAYING);
 for(int i=0;i<200&&!hold5;i++)loop();
 assert(hold5&&index4==70);
 int dry=writes;
 for(int k=70;k<109;k++)inject(packet(ANSWER,k,0,turn));
 spin(5);assert(hold5&&writes==dry);
 inject(packet(ANSWER,109,0,turn));spin(5);assert(!hold5&&writes>dry);
 inject(ends(110));
 for(int i=0;i<400&&stage!=IDLE;i++)loop();
 assert(stage==IDLE&&writes==118);wipe();
 puts("PASS open reply that runs dry refills 0.4 s before going on");

 fresh();record();commit();
 for(int k=0;k<70;k++)if(k!=30)inject(packet(ANSWER,k,0,turn));
 sent.clear();spin(200);
 bool asked=false;
 for(auto &p:sent){Frame f;memcpy(f.b,p.data(),N);if((p[1]==19||p[1]==MISSING)&&f.get(6,2)==30&&f.get(8,2)==0&&(p[10]&1))asked=true;}
 assert(asked&&stage==WAITING);
 inject(packet(ANSWER,30,0,turn));inject(ends(70));
 for(int i=0;i<400&&stage!=IDLE;i++)loop();
 assert(stage==IDLE&&writes==78);wipe();
 puts("PASS open reply gap is asked for with n=0 and repaired");

 // The longest answer: a minute of sound, made a little faster than it plays, with one piece lost on the way.
 fresh();record();commit();
 int fed=0;
 for(int i=0;i<20000&&stage!=IDLE;i++){
  if(fed<SAY){if(fed!=4321)deliver(packet(ANSWER,fed,0,turn));if(++fed==SAY)deliver(ends(SAY));}
  if(i==5000)deliver(packet(ANSWER,4321,0,turn));
  loop();
 }
 assert(stage==IDLE&&writes==SAY+8);wipe();
 puts("PASS a 60 second open reply plays to the end");

 // The same minute, arriving no faster than it plays, or 10% slower: a few seconds in hand, then no pause.
 for(int tenths:{100,110}){
  fresh();record();commit();
  int in=0,began=0,dried=0;uint32_t t0=millis();
  for(int i=0;i<200000&&stage!=IDLE;i++){
   while(in<SAY&&millis()-t0>=uint32_t(in*tenths/10)){deliver(packet(ANSWER,in,0,turn));if(++in==SAY)deliver(ends(SAY));}
   if(stage==WAITING)delay(1);
   loop();
   if(stage==PLAYING&&!began)began=in;
   if(hold5)++dried;
  }
  assert(stage==IDLE&&writes==SAY+8&&!dried);
  assert(tenths==100?began>=500&&began<=600:began>=950&&began<=1150);wipe();
 }
 puts("PASS a slow connection starts with enough in hand and never pauses");

 // The phone may ask for a lost block while the wearer is still talking.
 fresh();record(false);
 int before4=count4;uint8_t third[BODY];memcpy(third,store4->packets[3],BODY);
 sent.clear();inject(packet(FETCH,3,0,turn));spin(100);
 int again=0,fresh4=0;
 for(auto &p:sent)if(p[1]==VOICE){Frame f;memcpy(f.b,p.data(),N);if(f.get(6,2)==3){++again;assert(!memcmp(f.b+10,third,BODY));}else ++fresh4;}
 assert(stage==RECORD&&again==1&&count4==before4+fresh4&&fresh4>=9);
 sw=HIGH;spin(50);assert(stage==UPLOAD);
 // Many lost blocks take a while. The turn goes on as long as the phone asks for new ones.
 for(int k=4;k<8;k++){delay(20000);inject(packet(FETCH,k,0,turn));assert(stage==UPLOAD);}
 delay(31000);loop();assert(stage==IDLE);
 auto *bytes=(const uint8_t*)store4;
 for(size_t i=0;i<sizeof(Storage);i++)assert(!bytes[i]);
 wipe();
 puts("PASS lost voice is sent again while recording, and nothing said stays in memory");

 fresh();record();commit();
 for(int k=0;k<70;k++)inject(packet(ANSWER,k,0,turn));
 assert(stage==PLAYING);
 for(int i=0;i<200&&!hold5;i++)loop();
 delay(29000);loop();assert(stage==PLAYING);
 delay(2000);loop();assert(stage==IDLE);wipe();
 puts("PASS an open reply that stops coming is given up after 30 s");
}
