// Build-only. Embed a bounded, sorted list of read-only assets using the SDK.
#define NOMINMAX
#include <windows.h>
#include <compressapi.h>
#include <algorithm>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <vector>
namespace fs=std::filesystem;
int main(int argc,char** argv) {
    if(argc!=3) return 1;
    std::vector<fs::path> files={"rime.dll","retongue_typing.dll",argv[1]};
    for (auto root:{"data","licenses"})
        for(auto& item:fs::recursive_directory_iterator(root))
            if(item.is_regular_file() && item.path().parent_path()!="data/build") files.push_back(item.path());
    std::sort(files.begin()+3,files.end());
    std::vector<char> data;
    for(auto& path:files) {
        auto name=path==argv[1]?std::string("Retongue.exe"):path.string();
        auto len=static_cast<DWORD>(fs::file_size(path));
        if(name.size()>=128 || len>64000000) return 2;
        auto pos=data.size();
        data.resize(pos+132+len);
        memcpy(data.data()+pos,name.data(),name.size());
        memcpy(data.data()+pos+128,&len,4);
        std::ifstream stream(path,std::ios::binary);
        if(!stream.read(data.data()+pos+132,len)) return 3;
    }
    COMPRESSOR_HANDLE h{};
    if(!CreateCompressor(COMPRESS_ALGORITHM_LZMS,nullptr,&h)) return 4;
    SIZE_T n=0;
    Compress(h,data.data(),data.size(),nullptr,0,&n);
    if(!n) return 5;
    std::vector<char> encoded(n);
    if(!Compress(h,data.data(),data.size(),encoded.data(),n,&n)) return 6;
    CloseCompressor(h);
    std::ofstream f(argv[2],std::ios::binary);
    f.write(encoded.data(),static_cast<std::streamsize>(n));
    std::cout<<"Payload: "<<data.size()<<" -> "<<n<<" bytes\n";
    return f.good()?0:7;
}
