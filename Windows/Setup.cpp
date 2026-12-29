#define NOMINMAX
#include <windows.h>
#include <shlobj.h>
#include <winternl.h>
extern "C" __declspec(dllimport) LONG NTAPI RtlGetVersion(PRTL_OSVERSIONINFOW);
#include "Identifiers.h"
#include "Task.h"
#include "Profiles.h"
#include "Payload.h"
using std::wstring;
namespace {
constexpr auto uninstall=L"Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\RetongueW0";
constexpr const wchar_t* files[]={L"Retongue.exe",L"RetongueTSF.dll",L"RetongueTSF32.dll",L"LICENSE.ds-input.txt",L"Setup.exe",L"rime.dll",L"retongue_typing.dll"};
wstring dir,self;
bool pending=false;

bool supported() {
    USHORT process{},native{};
    OSVERSIONINFOEXW os{};
    os.dwOSVersionInfoSize=sizeof(os);
    if (!IsWow64Process2(GetCurrentProcess(),&process,&native) || native!=IMAGE_FILE_MACHINE_AMD64
        || RtlGetVersion(reinterpret_cast<PRTL_OSVERSIONINFOW>(&os))!=0) return false;
#ifdef W0_TEST_SERVER
    if (os.wProductType!=VER_NT_WORKSTATION) return true;
#endif
    return os.wProductType==VER_NT_WORKSTATION && os.dwMajorVersion==10 &&
        (os.dwBuildNumber==19045 || os.dwBuildNumber>=22000);
}
bool extract(int i) {
    auto resource=FindResourceW(nullptr,MAKEINTRESOURCEW(101+i),RT_RCDATA);
    if (!resource) return false;
    auto p=LockResource(LoadResource(nullptr,resource));
    auto n=SizeofResource(nullptr,resource);
    if (!p || !n) return false;
    HANDLE f=CreateFileW((dir+files[i]).c_str(),GENERIC_WRITE,0,nullptr,CREATE_NEW,0,nullptr);
    if (f==INVALID_HANDLE_VALUE) return false;
    DWORD written{};
    bool ok=WriteFile(f,p,n,&written,nullptr) && n==written;
    CloseHandle(f);
    return ok;
}
bool value(HKEY root,const wstring& path,REGSAM view,LPCWSTR name,const wstring& v) {
    HKEY h{};
    if (RegCreateKeyExW(root,path.c_str(),0,nullptr,0,KEY_SET_VALUE|view,nullptr,&h,nullptr)) return false;
    auto err=RegSetValueExW(h,name,0,REG_SZ,reinterpret_cast<const BYTE*>(v.c_str()),
        static_cast<DWORD>((v.size()+1)*sizeof(wchar_t)));
    RegCloseKey(h);
    return err==ERROR_SUCCESS;
}
bool erase(HKEY root,const wstring& path,REGSAM view) {
    auto rc=RegDeleteKeyExW(root,path.c_str(),view,0);
    return rc==ERROR_SUCCESS || rc==ERROR_FILE_NOT_FOUND || rc==ERROR_PATH_NOT_FOUND;
}
bool tsf(bool add) {
    ComPtr<ITfInputProcessorProfiles> p;
    ComPtr<ITfCategoryMgr> c;
    if (FAILED(CoCreateInstance(CLSID_TF_InputProcessorProfiles,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&p)))
        || FAILED(CoCreateInstance(CLSID_TF_CategoryMgr,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&c)))) return false;
    if (add && (FAILED(p->Register(serviceId)) ||
        FAILED(p->AddLanguageProfile(serviceId,language,profileId,L"Retongue",8,L"",0,0)))) return false;
    bool ok=true;
    for (auto cat : {&GUID_TFCAT_TIP_KEYBOARD,&GUID_TFCAT_TIPCAP_IMMERSIVESUPPORT}) {
        auto hr=add ? c->RegisterCategory(serviceId,*cat,serviceId) : c->UnregisterCategory(serviceId,*cat,serviceId);
        if (FAILED(hr)) ok=false;
    }
    if (!add) {
        p->RemoveLanguageProfile(serviceId,language,profileId);
        if (FAILED(p->Unregister(serviceId))) ok=false;
    }
    return ok;
}
bool enable(bool on) {
    ComPtr<ITfInputProcessorProfiles> p;
    if (FAILED(CoCreateInstance(CLSID_TF_InputProcessorProfiles,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&p)))) return false;
    BOOL enabled{};
    return SUCCEEDED(p->EnableLanguageProfile(serviceId,language,profileId,on))
        && SUCCEEDED(p->IsEnabledLanguageProfile(serviceId,language,profileId,&enabled)) && !!enabled==on;
}
bool machine(bool add) {
    auto folder=dir.substr(0,dir.size()-1);
    if (!add) {
        auto flags=GetFileAttributesW(folder.c_str());
        if (flags==INVALID_FILE_ATTRIBUTES || (flags&FILE_ATTRIBUTE_REPARSE_POINT)) return false;
    } else if (!CreateDirectoryW(folder.c_str(),nullptr)) return false;
    bool ok=true;
    if (add) {
        ok=payload::install(dir);
        for (int i=1;i<4 && ok;++i) ok=extract(i);
        if (ok) ok=CopyFileW(self.c_str(),(dir+files[4]).c_str(),TRUE)!=FALSE;
    } else ok=tsf(false);
    for (REGSAM view : {KEY_WOW64_64KEY,KEY_WOW64_32KEY}) {
        auto sub=wstring(comKey)+L"\\InprocServer32";
        if (add && ok) {
            ok=value(HKEY_LOCAL_MACHINE,sub,view,nullptr,dir+files[view==KEY_WOW64_64KEY?1:2])
                && value(HKEY_LOCAL_MACHINE,sub,view,L"ThreadingModel",L"Apartment");
        } else if (!add) {
            if (!erase(HKEY_LOCAL_MACHINE,sub,view) || !erase(HKEY_LOCAL_MACHINE,comKey,view)) ok=false;
        }
    }
    if (add) {
        if (ok && tsf(true)) return true;
        machine(false);
        return false;
    }
    // Task Scheduler may still be releasing the memory-mapped dictionaries.
    for(auto subtree:{L"data",L"licenses"}) {
        bool removed=false;
        for(int retry=0;retry<30;++retry) {
            if(payload::removeTree(dir+subtree)){removed=true;break;}
            Sleep(100);
        }
        if(!removed) ok=false;
    }
    for (auto file : files) {
        auto path=dir+file;
        bool removed=false;
        for (int retry=0;retry<20;++retry) {
            if (DeleteFileW(path.c_str()) || GetLastError()==ERROR_FILE_NOT_FOUND) { removed=true; break; }
            Sleep(100);
        }
        if (removed) continue;
#ifdef W0_TEST_SERVER
        wprintf(L"W0FAIL in use %s (%lu)\\n",file,GetLastError());
#endif
        if (!MoveFileExW(path.c_str(),nullptr,MOVEFILE_DELAY_UNTIL_REBOOT)) ok=false;
        else pending=true;
    }
    if (!RemoveDirectoryW(folder.c_str())) {
        if (pending) ok=MoveFileExW(folder.c_str(),nullptr,MOVEFILE_DELAY_UNTIL_REBOOT) && ok;
        else ok=false;
    }
    return ok;
}
bool elevated(bool add) {
    if (IsUserAnAdmin()) return machine(add);
    SHELLEXECUTEINFOW info{sizeof(SHELLEXECUTEINFOW)};
    info.fMask=SEE_MASK_NOCLOSEPROCESS;
    info.lpVerb=L"runas"; info.lpFile=self.c_str();
    info.lpParameters=add ? L"/register" : L"/remove";
    info.nShow=SW_HIDE;
    if (!ShellExecuteExW(&info) || !info.hProcess) return false;
    DWORD code=1;
    WaitForSingleObject(info.hProcess,INFINITE);
    GetExitCodeProcess(info.hProcess,&code);
    CloseHandle(info.hProcess);
    pending=code==3010;
    return pending || !code;
}
bool install() {
    if (!elevated(true)) return false;
    if (value(HKEY_CURRENT_USER,uninstall,0,L"DisplayName",L"Retongue 0.0.4 (Windows)")
        && value(HKEY_CURRENT_USER,uninstall,0,L"DisplayVersion",L"0.0.4")
        && value(HKEY_CURRENT_USER,uninstall,0,L"UninstallString",L"\""+dir+files[4]+L"\" /uninstall")
        && enable(true) && startup::configure(dir+files[0],true)) return true;
    enable(false);
    startup::configure(L"",false);
    if (elevated(false)) erase(HKEY_CURRENT_USER,uninstall,0);
    return false;
}
bool removeUser() {
    if (!startup::configure(L"",false)) return false;
    enable(false);
    if (!elevated(false)) {
        enable(true);
        startup::configure(dir+files[0],true);
        return false;
    }
    settings::eraseSettings();
    auto rc=RegDeleteTreeW(HKEY_CURRENT_USER,L"Software\\Microsoft\\CTF\\TIP\\{732AAE7A-D2F6-42A7-A2B5-363DDF2A0E58}");
    return (!rc || rc==ERROR_FILE_NOT_FOUND || rc==ERROR_PATH_NOT_FOUND) && erase(HKEY_CURRENT_USER,uninstall,0);
}
}
int WINAPI wWinMain(HINSTANCE,HINSTANCE,PWSTR args,int) try {
    bool quiet=wcsstr(args,L"/silent")!=nullptr;
    auto show=[quiet](LPCWSTR text,UINT mode=MB_OK|MB_ICONINFORMATION) {
        return quiet ? IDOK : MessageBoxW(nullptr,text,L"Retongue 0.0.4 · Windows 测试版",mode);
    };
    if (!supported()) {
        show(L"仅支持 x64 电脑上的 Windows 10 22H2 和 Windows 11。此系统不受支持，未安装文件。",MB_ICONWARNING);
        return ERROR_OLD_WIN_VERSION;
    }
    wchar_t path[MAX_PATH]{};
    if (FAILED(SHGetFolderPathW(nullptr,CSIDL_PROGRAM_FILES,nullptr,0,path))) return 2;
    dir=wstring(path)+L"\\RetongueW0\\";
    auto n=GetModuleFileNameW(nullptr,path,MAX_PATH);
    if (!n || n>=MAX_PATH || FAILED(CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED))) return 3;
    self=path;
    if (!wcscmp(args,L"/register") || !wcscmp(args,L"/remove")) {
        if (!IsUserAnAdmin() || !machine(!wcscmp(args,L"/register"))) return 4;
        return pending ? 3010 : 0;
    }
    bool uninstalling=wcsstr(args,L"/uninstall")!=nullptr;
    if (show(uninstalling? L"卸载 Retongue 测试版？正在使用的应用会保持打开。":
            L"安装 Retongue 输入法测试版？\n\n本地生成拼音和粤拼词表，安装期间请稍候。未配置云端服务时可以离线打字。\n安装需要管理员确认，日常运行使用普通用户权限。",
            MB_OKCANCEL|MB_ICONQUESTION)!=IDOK) return ERROR_CANCELLED;
    if (!(uninstalling? removeUser():install())) {
        show(L"操作未完成。请检查是否已安装、是否允许管理员确认，以及任务计划程序是否可用。",MB_ICONERROR);
        return 5;
    }
    show(pending? L"已取消注册。部分文件正在使用，重启电脑后将自动删除。":
        uninstalling ? L"卸载完成。":L"安装完成。按 Win + 空格选择 Retongue。点击托盘 R 设置语言和翻译服务。\n如果列表未刷新，请注销 Windows 后重新登录。");
    CoUninitialize();
    return pending ? 3010 : 0;
} catch (...) { return 6; }
