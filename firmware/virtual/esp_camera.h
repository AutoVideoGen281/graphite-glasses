#pragma once
#include "Arduino.h"
enum {LEDC_CHANNEL_0,LEDC_TIMER_0,PIXFORMAT_JPEG,FRAMESIZE_QQVGA,CAMERA_FB_IN_PSRAM,CAMERA_GRAB_WHEN_EMPTY};
const int ESP_OK=0;
struct camera_config_t{
 int ledc_channel,ledc_timer,pin_d0,pin_d1,pin_d2,pin_d3,pin_d4,pin_d5,pin_d6,pin_d7,pin_xclk,pin_pclk,pin_vsync,pin_href,pin_sccb_sda,pin_sccb_scl,pin_pwdn,pin_reset,xclk_freq_hz,pixel_format,frame_size,jpeg_quality,fb_count,fb_location,grab_mode;
};
struct camera_fb_t {int format;size_t len;const uint8_t* buf;};
uint8_t scene[8193];size_t sceneSize;
int cameraFault=0,starts=0,stops=0,framesRead=0,framesReturned=0;
bool psramFound(){return cameraFault!=1;}
int esp_camera_init(camera_config_t* c){
 assert(c->pin_pwdn==41&&c->pin_reset==42&&pins7[21]==LOW);pins7[41]=LOW;pins7[42]=HIGH;
 assert(c->pin_xclk==10&&c->pin_sccb_sda==1&&c->pin_sccb_scl==2);
 assert(c->pin_vsync==38&&c->pin_href==47&&c->pin_pclk==13);
 assert(c->pin_d0==15&&c->pin_d1==17&&c->pin_d2==18&&c->pin_d3==16);
 assert(c->pin_d4==14&&c->pin_d5==12&&c->pin_d6==11&&c->pin_d7==48);
 if(cameraFault==2)return -1;
 ++starts;return 0;
}
camera_fb_t* esp_camera_fb_get(){
 static camera_fb_t r;
 if(cameraFault==3)return nullptr;
 ++framesRead;r.format=cameraFault==4?-1:PIXFORMAT_JPEG;r.len=cameraFault==5?8193:sceneSize;r.buf=scene;return &r;
}
void esp_camera_fb_return(camera_fb_t*){++framesReturned;}
void esp_camera_deinit(){++stops;}
