#define NOMINMAX
#include <windows.h>
#include <wrl/client.h>
#include <cstdio>
#include <string>
#include "Identifiers.h"
using Microsoft::WRL::ComPtr;

#define CHECK(x) do { if(!(x)) { std::printf("Brand check failed at line %d\n",__LINE__); return 1; } } while(false)
BOOL CALLBACK countManifest(HMODULE,LPCWSTR,LPWSTR,LONG_PTR count) {
    ++*reinterpret_cast<int*>(count);
    return TRUE;
}

bool manifest(LPCWSTR file,bool perMonitor) {
    HMODULE image=LoadLibraryExW(file,nullptr,LOAD_LIBRARY_AS_DATAFILE|LOAD_LIBRARY_AS_IMAGE_RESOURCE);
    if(!image)return false;
    int count=0;
    EnumResourceNamesW(image,RT_MANIFEST,countManifest,reinterpret_cast<LONG_PTR>(&count));
    auto info=FindResourceW(image,MAKEINTRESOURCEW(1),RT_MANIFEST);
    auto bytes=info?static_cast<const char*>(LockResource(LoadResource(image,info))):nullptr;
    std::string xml=bytes?std::string(bytes,SizeofResource(image,info)):std::string{};
    FreeLibrary(image);
    return count==1 && xml.find("Microsoft.Windows.Common-Controls")!=std::string::npos &&
           xml.find("6.0.0.0")!=std::string::npos && xml.find("asInvoker")!=std::string::npos &&
           (xml.find("PerMonitorV2")!=std::string::npos)==perMonitor;
}

int wmain(int argc,wchar_t** argv) {
    CHECK(argc==2 && SUCCEEDED(CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED)));
    if(!wcscmp(argv[1],L"manifests")) {
        CHECK(manifest(L"Retongue-0.0.4-win-test-x64.exe",false));
        CHECK(manifest(L"TestSetup.exe",false));
        CHECK(manifest(L"Retongue.exe",true));
        CHECK(manifest(L"Instrumented.exe",true));
        puts("W0PASS embedded manifests, common controls, elevation and DPI");
        return 0;
    }
    ComPtr<ITfCategoryMgr> mgr;
    ComPtr<IEnumGUID> categories;
    CHECK(SUCCEEDED(CoCreateInstance(CLSID_TF_CategoryMgr,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&mgr))));
    bool branded=wcscmp(argv[1],L"clean") && wcscmp(argv[1],L"legacy");
    bool tray=false;
    HRESULT hr=mgr->EnumCategoriesInItem(serviceId,&categories);
    CHECK(SUCCEEDED(hr) || !branded);
    GUID id{};
    while(categories && categories->Next(1,&id,nullptr)==S_OK) {
        CHECK(id!=GUID_TFCAT_TIPCAP_SECUREMODE);
        if(id==GUID_TFCAT_TIPCAP_SYSTRAYSUPPORT) tray=true;
    }
    CHECK(tray==branded);
    if(!wcscmp(argv[1],L"clean")) return 0;
    const auto key=L"SOFTWARE\\Microsoft\\CTF\\TIP\\{732AAE7A-D2F6-42A7-A2B5-363DDF2A0E58}\\LanguageProfile\\0x00000804\\{163EE5FA-0CA4-49A5-87E2-0EE49C42A23A}";
    wchar_t path[MAX_PATH]{};
    DWORD bytes=sizeof(path),index=0;
    auto read=RegGetValueW(HKEY_LOCAL_MACHINE,key,L"IconFile",RRF_RT_REG_SZ|RRF_RT_REG_EXPAND_SZ,nullptr,path,&bytes);
    if(!branded) { CHECK(!path[0]); return 0; }
    CHECK(read==ERROR_SUCCESS && !_wcsicmp(path,(std::wstring(argv[1])+L"\\RetongueTSF.dll").c_str()));
    bytes=sizeof(index);
    CHECK(!RegGetValueW(HKEY_LOCAL_MACHINE,key,L"IconIndex",RRF_RT_REG_DWORD,nullptr,&index,&bytes));
    CHECK(static_cast<int>(index)==-101);
    for(auto file:{L"RetongueTSF.dll",L"RetongueTSF32.dll",L"Retongue.exe",L"Setup.exe"}) {
        auto full=std::wstring(argv[1])+L"\\"+file;
        for(int size:{16,32}) {
            HICON icon{};
            UINT resource{};
            CHECK(PrivateExtractIconsW(full.c_str(),static_cast<int>(index),size,size,&icon,&resource,1,0)==1 && icon);
            ICONINFO info{};
            BITMAP bitmap{};
            CHECK(GetIconInfo(icon,&info) && GetObjectW(info.hbmColor,sizeof(bitmap),&bitmap));
            CHECK(bitmap.bmWidth==size && bitmap.bmHeight==size && bitmap.bmBitsPixel==32);
            DeleteObject(info.hbmColor);DeleteObject(info.hbmMask);DestroyIcon(icon);
        }
    }
    puts("W0PASS TSF icon path, index, 16/32 extraction and tray category");
}
