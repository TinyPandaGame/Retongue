#pragma once
#include <compressapi.h>
#include <filesystem>
#include <vector>
namespace payload {
namespace fs=std::filesystem;
inline bool install(const std::wstring& dir) {
    auto r=FindResourceW(nullptr,MAKEINTRESOURCEW(101),RT_RCDATA);
    if(!r) return false;
    auto encoded=LockResource(LoadResource(nullptr,r));
    auto bytes=SizeofResource(nullptr,r);
    DECOMPRESSOR_HANDLE h{};
    if (!encoded || !CreateDecompressor(COMPRESS_ALGORITHM_LZMS,nullptr,&h)) return false;
    SIZE_T n=0;
    Decompress(h,encoded,bytes,nullptr,0,&n);
    if(!n || n>128*1024*1024) {CloseDecompressor(h);return false;}
    std::vector<char> data(n);
    bool ok=Decompress(h,encoded,bytes,data.data(),data.size(),&n)!=FALSE;
    CloseDecompressor(h);
    if(!ok || n!=data.size()) return false;
    for(auto folder:{L"data",L"data\\opencc",L"licenses"})
        if(!CreateDirectoryW((dir+folder).c_str(),nullptr)) return false;
    for(size_t i=0;i<n;) {
        if(n-i<132 || data[i+127]) return false;
        std::string name(data.data()+i);
        DWORD length{};
        memcpy(&length,data.data()+i+128,4);
        i+=132;
        if(length>n-i || name.empty() || name[0]=='\\' || name.find("..")!=name.npos
          || name.find_first_of(":/")!=name.npos) return false;
        auto file=fs::path(dir)/name;
        HANDLE f=CreateFileW(file.c_str(),GENERIC_WRITE,0,nullptr,CREATE_NEW,FILE_ATTRIBUTE_NORMAL,nullptr);
        if(f==INVALID_HANDLE_VALUE) return false;
        DWORD written{};
        ok=WriteFile(f,data.data()+i,length,&written,nullptr) && written==length;
        CloseHandle(f);
        if(!ok) return false;
        i+=length;
    }
    STARTUPINFOW si{}; si.cb=sizeof(si);
    PROCESS_INFORMATION pi{};
    auto exe=dir+L"Retongue.exe";
    auto command=L"\""+exe+L"\" /prepare";
    if(!CreateProcessW(exe.c_str(),command.data(),nullptr,nullptr,FALSE,0,nullptr,dir.c_str(),&si,&pi)) return false;
    CloseHandle(pi.hThread);
    DWORD code=1;
    WaitForSingleObject(pi.hProcess,INFINITE);
    ok=GetExitCodeProcess(pi.hProcess,&code) && code==0;
    CloseHandle(pi.hProcess);
    return ok;
}
inline bool removeTree(const fs::path& path) {
    auto attr=GetFileAttributesW(path.c_str());
    if(attr==INVALID_FILE_ATTRIBUTES) return GetLastError()==ERROR_FILE_NOT_FOUND || GetLastError()==ERROR_PATH_NOT_FOUND;
    if(attr&FILE_ATTRIBUTE_REPARSE_POINT) return false;
    if(!(attr&FILE_ATTRIBUTE_DIRECTORY)) return DeleteFileW(path.c_str())!=FALSE;
    std::error_code ec;
    for(auto it=fs::directory_iterator(path,ec);!ec && it!=fs::directory_iterator();it.increment(ec))
        if(!removeTree(it->path())) return false;
    return !ec && RemoveDirectoryW(path.c_str());
}
}
