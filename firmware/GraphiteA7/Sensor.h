#pragma once
// Custom camera profile.
#if defined(GRAPHITE_PICO6)
#include "esp_camera.h"
inline void parkCamera(){pinMode(pin6::RESET_N,OUTPUT);digitalWrite(pin6::RESET_N,LOW);pinMode(pin6::PWDN,OUTPUT);digitalWrite(pin6::PWDN,HIGH);}
inline size_t snapshot(uint8_t* dest){
 // Graphite PICO A7. Active-low software status LED, not a privacy interlock.
 pinMode(pin6::LED_N,OUTPUT);digitalWrite(pin6::LED_N,LOW);
 camera_config_t cfg{};
 cfg.ledc_channel=LEDC_CHANNEL_0;cfg.ledc_timer=LEDC_TIMER_0;
 cfg.pin_d0=pin6::D0;cfg.pin_d1=pin6::D1;cfg.pin_d2=pin6::D2;cfg.pin_d3=pin6::D3;
 cfg.pin_d4=pin6::D4;cfg.pin_d5=pin6::D5;cfg.pin_d6=pin6::D6;cfg.pin_d7=pin6::D7;
 cfg.pin_xclk=pin6::XCLK;cfg.pin_pclk=pin6::PCLK;cfg.pin_vsync=pin6::VSYNC;cfg.pin_href=pin6::HREF;
 cfg.pin_sccb_sda=pin6::SDA;cfg.pin_sccb_scl=pin6::SCL;
 cfg.pin_pwdn=pin6::PWDN;cfg.pin_reset=pin6::RESET_N;cfg.xclk_freq_hz=20000000;
 cfg.pixel_format=PIXFORMAT_JPEG;cfg.frame_size=FRAMESIZE_QQVGA;cfg.jpeg_quality=20;
 cfg.fb_count=1;cfg.fb_location=CAMERA_FB_IN_PSRAM;cfg.grab_mode=CAMERA_GRAB_WHEN_EMPTY;
 size_t n=0;
 if(psramFound()&&esp_camera_init(&cfg)==ESP_OK){
  for(int i=0;i<4;i++){
   camera_fb_t* f=esp_camera_fb_get();if(!f)break;
   if(i==3 && f->format==PIXFORMAT_JPEG && f->len<=8192 && f->len>=4){
    n=f->len;memcpy(dest,f->buf,n);
   }
   esp_camera_fb_return(f);
  }
  esp_camera_deinit();
 }
 parkCamera();digitalWrite(pin6::LED_N,HIGH);return n;
}
#else
inline size_t snapshot(uint8_t*){Serial.println("No camera on generic S3. Use j for test JPEG.");return 0;}
#endif
