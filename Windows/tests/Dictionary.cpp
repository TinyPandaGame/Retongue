#include <algorithm>
#ifdef _WIN32
#include <windows.h>

#endif
#include "../Dictionary.h"
#include <cassert>
#include <cstdio>
int main(int argc,char** argv) {
    assert(argc==3);
    assert(dictionary::init(argv[1],argv[2],true));
    auto contains=[](uint32_t lang,const char* raw,const std::string& expected){
        char out[5][256]{};
        auto n=dictionary::lookup(lang,raw,0,out[0]);
        for (uint32_t i=0;i<n;++i) {
            auto end=std::find(out[i],out[i]+256,0);
            if (std::string(out[i],end)==expected) return true;
        }
        return false;
    };
    assert(contains(0,"nihao","你好"));
    assert(contains(0,"ceshi","测试"));
    assert(contains(1,"ceshi","測試"));
    assert(contains(2,"neihou","你好"));
    dictionary::close();
    puts("PASS dictionary simplified traditional Cantonese");
}
