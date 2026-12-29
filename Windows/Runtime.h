#pragma once
#include <string>
#include <cstdint>
#include "w0.h"
struct Editor;
using Lookup=uint32_t (*)(uint32_t,const char*,uint32_t,char*);
extern "C" {
bool rt_config(const char*,const char*,const char*,uint32_t,const char*);
bool rt_scene_preset(uint32_t,wchar_t*,size_t);
Editor* rt_create(uint32_t,uint32_t,uint32_t,uint32_t,Lookup,const char*);
void rt_drop(Editor*);
bool rt_step(Editor*,uint32_t,const wchar_t*,uint32_t,W0Reply*);
}
inline std::string utf8(const std::wstring& s) {
    if(s.empty()) return {};
    int bytes=WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,s.c_str(),-1,nullptr,0,nullptr,nullptr);
    if(!bytes) return {};
    std::string out(bytes,'\0');
    WideCharToMultiByte(CP_UTF8,WC_ERR_INVALID_CHARS,s.c_str(),-1,out.data(),bytes,nullptr,nullptr);
    out.pop_back();
    return out;
}
