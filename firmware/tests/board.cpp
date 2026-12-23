// Host driver for the actual sketch. Each line represents one external stimulus.
#define GRAPHITE_BENCH_AUTOPLAY 1
#include "../harness.cpp"
#include <iostream>
int main(int argc,char** argv){
 assert(argc==2);
 int16_t reference[166*160];
 ifstream clipFile(argv[1],ios::binary);
 assert(clipFile.read((char*)reference,sizeof reference));
 assert(clipFile.peek()==EOF);
 setup();link4(185);turn=21;
 for(int i=0;i<4800000;i++)voiceIn[i]=int16_t((i%100)*20-1000);
 string cmd;
 while(cin>>cmd){
  if(cmd=="press"||cmd=="short"||cmd=="cap"){
   assert(stage==IDLE);reads=writes=peak=0;
   sw=LOW;spin(cmd=="short"?252:cmd=="cap"?ASK+260:290);
  }else if(cmd=="release"){sw=HIGH;spin(50);}
  else if(cmd=="cancel"){sw=LOW;spin(45);sw=HIGH;spin(50);}
  else if(cmd=="disconnect"){serv.cb->onDisconnect(&serv);loop();wipe();}
  else if(cmd=="connect"){link4(185);loop();}
  else if(cmd=="tick"){spin(260);}
  else if(cmd=="expire"){delay(91000);loop();}
  else if(cmd=="fail"){fault=2;loop();fault=0;}
  else if(cmd=="stall"){delay(6);loop();}
  else {
   assert(cmd.size()==N*2);Frame f;
   for(int i=0;i<N;i++)f.b[i]=stoi(cmd.substr(i*2,2),nullptr,16);
   delay(6);inject(f);
  }
  for(auto &p:sent){assert(p.size()==N);for(auto b:p)printf("%02x",b);puts("");}
  sent.clear();
  if(stage==IDLE){
   wipe();
   if(writes==174){
    // Require at least 15 dB signal-to-noise after ADPCM, including repairs.
    double signal=0,error=0;
    for(size_t i=0;i<sizeof(reference)/sizeof(reference[0]);++i){
     double a=reference[i],d=a-voiceOut[i];
     signal+=a*a;error+=d*d;
    }
    assert(signal>0 && signal>31.623*error);
   }
  }
  printf(". %u %d %d %d %d\n",turn,count4,writes,peak,int(stage==IDLE));
  fflush(stdout);
 }
}
