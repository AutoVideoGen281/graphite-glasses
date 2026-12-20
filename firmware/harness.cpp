#include "GraphiteA7/GraphiteA7.ino"
#include <fstream>
using namespace std;
void spin(int n){while(n-->0)loop();}
void inject(Frame f){auto &ch=channels[2];ch.data.assign(f.b,f.b+N);ch.cb->onWrite(&ch);loop();}
void link4(int mtu){esp_ble_gatts_cb_param_t x{{uint16_t(mtu)}};serv.cb->onMtuChanged(&serv,&x);sub4->enabled=true;}
auto &sent=channels[1].sent;
void wipe(){
 assert(stage==IDLE&&!listening);
 for(size_t i=0;i<sizeof(Storage);i++)assert(!((uint8_t*)store4)[i]);
}
