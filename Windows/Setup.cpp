#define NOMINMAX
#include <windows.h>
#include <shlobj.h>
#include <winternl.h>
extern "C" __declspec(dllimport) LONG NTAPI RtlGetVersion(PRTL_OSVERSIONINFOW);
#include "Identifiers.h"
#include "Brand.h"
#pragma comment(linker, "/manifestdependency:\"type='win32' name='Microsoft.Windows.Common-Controls' version='6.0.0.0' processorArchitecture='*' publicKeyToken='6595b64144ccf1df' language='*'\"")
#include "Task.h"
#include "SettingsLauncher.h"
#include "Profiles.h"
#include "Payload.h"
using std::wstring;
namespace {
constexpr auto uninstall=L"Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\RetongueW0";
constexpr const wchar_t* files[]={L"Retongue.exe",L"RetongueTSF.dll",L"RetongueTSF32.dll",L"LICENSE.ds-input.txt",L"Setup.exe",L"rime.dll",L"retongue_typing.dll"};
wstring dir,self;
bool pending=false;

// This runs in the installing user's session, never in the elevated worker.
bool settingsLink(bool add,bool verifyOnly=false) {
    wchar_t programs[MAX_PATH]{};
    if (FAILED(SHGetFolderPathW(nullptr,CSIDL_PROGRAMS|(add?CSIDL_FLAG_CREATE:0),nullptr,0,programs))) return false;
    const auto path=wstring(programs)+L"\\Retongue 设置.lnk";
    const auto server=dir+files[0];
    auto attr=GetFileAttributesW(path.c_str());
    if(attr==INVALID_FILE_ATTRIBUTES) {
        if(verifyOnly)return false;
        if(GetLastError()!=ERROR_FILE_NOT_FOUND)return false;
        if(!add)return true;
    } else if(attr&(FILE_ATTRIBUTE_REPARSE_POINT|FILE_ATTRIBUTE_DIRECTORY))return !add;
    ComPtr<IShellLinkW> link;
    ComPtr<IPersistFile> file;
    if(FAILED(CoCreateInstance(CLSID_ShellLink,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&link)))
        || FAILED(link.As(&file)))return false;
    if(attr!=INVALID_FILE_ATTRIBUTES) {
        // Don't overwrite or remove an unrelated shortcut with the same name.
        wchar_t raw[MAX_PATH]{},target[MAX_PATH]{},args[MAX_PATH]{};
        if(FAILED(file->Load(path.c_str(),STGM_READ)) ||
           FAILED(link->GetPath(raw,MAX_PATH,nullptr,SLGP_RAWPATH)) ||
           FAILED(link->GetArguments(args,MAX_PATH)))return !add;
        auto length=ExpandEnvironmentStringsW(raw,target,MAX_PATH);
        if(!length || length>MAX_PATH || _wcsicmp(target,server.c_str()) ||
           wcscmp(args,launcher::arguments))return !add;
        if(verifyOnly) {
            int index=-1;
            return SUCCEEDED(link->GetIconLocation(raw,MAX_PATH,&index)) && !index &&
                ExpandEnvironmentStringsW(raw,target,MAX_PATH) && !_wcsicmp(target,server.c_str());
        }
        if(!add) {
            file.Reset();link.Reset();
            if(!DeleteFileW(path.c_str()))return false;
            SHChangeNotify(SHCNE_DELETE,SHCNF_PATHW,path.c_str(),nullptr);
            return true;
        }
    }
    if (FAILED(link->SetPath(server.c_str())) || FAILED(link->SetArguments(launcher::arguments))
        || FAILED(link->SetWorkingDirectory(dir.substr(0,dir.size()-1).c_str()))
        || FAILED(link->SetIconLocation(server.c_str(),0))
        || FAILED(link->SetDescription(L"设置输入语言、翻译服务和场景"))
        || FAILED(file->Save(path.c_str(),TRUE)))return false;
    SHChangeNotify(attr==INVALID_FILE_ATTRIBUTES?SHCNE_CREATE:SHCNE_UPDATEITEM,SHCNF_PATHW,path.c_str(),nullptr);
    return true;
}
INT_PTR CALLBACK finishDialog(HWND w,UINT msg,WPARAM wp,LPARAM lp) {
    if(msg==WM_INITDIALOG) {
        brand::windowIcons(w,GetDpiForWindow(w));
        SetDlgItemTextW(w,106,reinterpret_cast<LPCWSTR>(lp));
        return TRUE;
    }
    if(msg==WM_DESTROY)brand::release(w);
    if(msg==WM_CLOSE || (msg==WM_COMMAND && LOWORD(wp)==IDCANCEL)) {EndDialog(w,IDCANCEL);return TRUE;}
    if(msg==WM_COMMAND && LOWORD(wp)==IDOK) {EndDialog(w,IDOK);return TRUE;}
    return FALSE;
}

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
bool extract(int i,const wstring& dest) {
    auto resource=FindResourceW(nullptr,MAKEINTRESOURCEW(101+i),RT_RCDATA);
    if (!resource) return false;
    auto p=LockResource(LoadResource(nullptr,resource));
    auto n=SizeofResource(nullptr,resource);
    if (!p || !n) return false;
    HANDLE f=CreateFileW((dest+files[i]).c_str(),GENERIC_WRITE,0,nullptr,CREATE_NEW,0,nullptr);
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
bool tsf(bool add,bool branded=true) {
    const auto icon=branded?dir+files[1]:wstring{};
    ComPtr<ITfInputProcessorProfiles> p;
    ComPtr<ITfCategoryMgr> c;
    if (FAILED(CoCreateInstance(CLSID_TF_InputProcessorProfiles,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&p)))
        || FAILED(CoCreateInstance(CLSID_TF_CategoryMgr,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(&c)))) return false;
    if (add && (FAILED(p->Register(serviceId)) ||
        FAILED(p->AddLanguageProfile(serviceId,language,profileId,L"Retongue",8,icon.c_str(),
                                     static_cast<ULONG>(icon.size()),branded?static_cast<ULONG>(-IDI_RETONGUE):0)))) return false;
    bool ok=true;
    for (auto cat : {&GUID_TFCAT_TIP_KEYBOARD,&GUID_TFCAT_TIPCAP_IMMERSIVESUPPORT}) {
        auto hr=add ? c->RegisterCategory(serviceId,*cat,serviceId) : c->UnregisterCategory(serviceId,*cat,serviceId);
        if (FAILED(hr)) ok=false;
    }
    auto tray=add && branded ? c->RegisterCategory(serviceId,GUID_TFCAT_TIPCAP_SYSTRAYSUPPORT,serviceId)
                             : c->UnregisterCategory(serviceId,GUID_TFCAT_TIPCAP_SYSTRAYSUPPORT,serviceId);
    if(FAILED(tray)) ok=false;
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
enum Step : DWORD { access=1, check, prepare, replaceFiles, rollback, scheduler, registration, activation, cleanup };
Step step=access;
DWORD errorCode=ERROR_GEN_FAILURE;
bool fail(Step where,DWORD code=GetLastError()) {
    step=where;
    errorCode=code ? code : ERROR_GEN_FAILURE;
    return false;
}
wstring failure() {
    constexpr LPCWSTR labels[]={L"",L"管理员确认",L"核对旧版安装",L"解压程序和生成词表",L"替换旧版文件",
        L"还原旧版文件",L"更新启动任务",L"注册输入法",L"启用输入法",L"清理安装文件"};
    wstring message=wstring(labels[step])+L"失败（错误码 "+std::to_wstring(errorCode)+L"）。";
    if (step==check) message+=L"\n安装信息不完整或属于其他用户。请使用原安装账户检查已安装的应用。";
    if (step==replaceFiles) message+=L"\n请保存工作，重启电脑后再运行安装包。";
    if (step==scheduler) message+=L"\n请检查 Windows 任务计划程序服务。";
    if (step==access && errorCode==ERROR_CANCELLED) message=L"已取消管理员确认。";
    return message;
}
bool matches(HKEY root,const wstring& key,DWORD flags,LPCWSTR name,const wstring& expected) {
    wchar_t data[MAX_PATH+64]{};
    DWORD size=sizeof(data);
    return RegGetValueW(root,key.c_str(),name,flags|RRF_RT_REG_SZ,nullptr,data,&size)==ERROR_SUCCESS
        && !_wcsicmp(data,expected.c_str());
}
bool installed() {
    auto attr=GetFileAttributesW(dir.substr(0,dir.size()-1).c_str());
    auto key=wstring(comKey)+L"\\InprocServer32";
    return attr!=INVALID_FILE_ATTRIBUTES && (attr&FILE_ATTRIBUTE_DIRECTORY) && !(attr&FILE_ATTRIBUTE_REPARSE_POINT)
        && matches(HKEY_LOCAL_MACHINE,key,RRF_SUBKEY_WOW6464KEY,nullptr,dir+files[1])
        && matches(HKEY_LOCAL_MACHINE,key,RRF_SUBKEY_WOW6432KEY,nullptr,dir+files[2]);
}
bool unpack(const wstring& dest) {
    if (!payload::install(dest)) return false;
    for (int i=1;i<4;++i) if (!extract(i,dest)) return false;
    return CopyFileW(self.c_str(),(dest+files[4]).c_str(),TRUE)!=FALSE;
}
bool moveEntry(const wstring& from,const wstring& to) {
    for(int attempt=0;attempt<30;++attempt) {
        if (MoveFileW(from.c_str(),to.c_str())) return true;
        auto rc=GetLastError();
        if ((rc!=ERROR_ACCESS_DENIED && rc!=ERROR_SHARING_VIOLATION) || attempt==29) return false;
        Sleep(100);
    }
    return false;
}
// Never uninstall the live profile or erase credentials during an upgrade.
// Only move known entries. Keep rollback files until all new entries are in place.
#ifdef W0_TEST_SERVER
bool failProfile=false;
#endif
bool upgrade() {
    if (!installed()) return fail(check,ERROR_INVALID_DATA);
    GUID id{};
    wchar_t guid[40]{};
    if (FAILED(CoCreateGuid(&id)) || !StringFromGUID2(id,guid,40)) return fail(prepare,ERROR_GEN_FAILURE);
    auto root=dir.substr(0,dir.size()-1)+L".swap-"+guid;
    if (!CreateDirectoryW(root.c_str(),nullptr)) return fail(prepare);
    auto next=root+L"\\";
    auto old=next+L"previous\\";
    if (!CreateDirectoryW((next+L"previous").c_str(),nullptr) || !unpack(next)) {
        fail(prepare);
        payload::removeTree(root);
        return false;
    }
    std::vector<wstring> names(std::begin(files),std::end(files));
    names.emplace_back(L"data");
    names.emplace_back(L"licenses");
    struct Move { wstring live,saved,fresh; bool backed=false,placed=false; };
    std::vector<Move> entries;
    for (const auto& name:names) entries.push_back({dir+name,old+name,next+name});
    for (auto& e:entries) {
        auto attrs=GetFileAttributesW(e.live.c_str());
        if (attrs!=INVALID_FILE_ATTRIBUTES) {
            if (attrs&FILE_ATTRIBUTE_REPARSE_POINT) { fail(check,ERROR_INVALID_DATA); break; }
            if (!moveEntry(e.live,e.saved)) { fail(replaceFiles); break; }
            e.backed=true;
        } else if (GetLastError()!=ERROR_FILE_NOT_FOUND) { fail(replaceFiles); break; }
        if (!moveEntry(e.fresh,e.live)) { fail(replaceFiles); break; }
        e.placed=true;
    }
    // W0 and the previous full build registered an empty icon and no tray capability.
    // Inspect the backup as data only. An old DLL can still be mapped by a host.
    bool replaced=entries.back().placed;
    bool wasBranded=false;
    bool registered=false;
    if(replaced) {
        auto prior=LoadLibraryExW((old+files[1]).c_str(),nullptr,LOAD_LIBRARY_AS_DATAFILE|LOAD_LIBRARY_AS_IMAGE_RESOURCE);
        if(prior) {
            wasBranded=FindResourceW(prior,MAKEINTRESOURCEW(IDI_RETONGUE),RT_GROUP_ICON)!=nullptr;
            FreeLibrary(prior);
            registered=tsf(true);
#ifdef W0_TEST_SERVER
            if(failProfile)registered=false;
#endif
        } else replaced=false;
        if(!registered)fail(registration,ERROR_WRITE_FAULT);
    }
    if (!registered) {
        bool restored=true;
        for(auto it=entries.rbegin();it!=entries.rend();++it) {
            if (it->placed && !moveEntry(it->live,it->fresh)) restored=false;
            if (it->backed && !moveEntry(it->saved,it->live)) restored=false;
        }
        if (restored && replaced) restored=tsf(true,wasBranded);
        if (!restored) return fail(rollback);
        payload::removeTree(root);
        return false;
    }
    // An app may still have an old DLL mapped. Never queue deletion of the live path.
    if (!payload::removeTree(root)) {
        for(const auto& e:entries) {
            auto attr=GetFileAttributesW(e.saved.c_str());
            if (attr==INVALID_FILE_ATTRIBUTES) continue;
            if (payload::removeTree(e.saved)) continue;
            if ((attr&FILE_ATTRIBUTE_DIRECTORY) || !MoveFileExW(e.saved.c_str(),nullptr,MOVEFILE_DELAY_UNTIL_REBOOT))
                return fail(cleanup);
        }
        if ((!RemoveDirectoryW((next+L"previous").c_str()) && GetLastError()!=ERROR_FILE_NOT_FOUND &&
             !MoveFileExW((next+L"previous").c_str(),nullptr,MOVEFILE_DELAY_UNTIL_REBOOT))
            || !MoveFileExW(root.c_str(),nullptr,MOVEFILE_DELAY_UNTIL_REBOOT)) return fail(cleanup);
        pending=true;
    }
    return true;
}
bool machine(bool add) {
    auto folder=dir.substr(0,dir.size()-1);
    if (!add) {
        auto flags=GetFileAttributesW(folder.c_str());
        if (flags==INVALID_FILE_ATTRIBUTES || (flags&FILE_ATTRIBUTE_REPARSE_POINT)) return false;
    } else if (!CreateDirectoryW(folder.c_str(),nullptr)) return fail(check);
    bool ok=true;
    if (add) {
        ok=unpack(dir);
        if (!ok) { fail(prepare); payload::removeTree(folder); return false; }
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
        fail(registration,ERROR_GEN_FAILURE);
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
bool elevated(bool add,bool updating=false) {
    step=add ? registration : cleanup;
    if (IsUserAnAdmin()) return updating ? upgrade() : machine(add);
    SHELLEXECUTEINFOW info{sizeof(SHELLEXECUTEINFOW)};
    info.fMask=SEE_MASK_NOCLOSEPROCESS;
    info.lpVerb=L"runas"; info.lpFile=self.c_str();
    info.lpParameters=updating ? L"/upgrade" : add ? L"/register" : L"/remove";
    info.nShow=SW_HIDE;
    if (!ShellExecuteExW(&info) || !info.hProcess) return fail(access);
    DWORD code=1;
    WaitForSingleObject(info.hProcess,INFINITE);
    GetExitCodeProcess(info.hProcess,&code);
    CloseHandle(info.hProcess);
    pending=code==3010;
    if (pending || !code) return true;
    if ((code>>24)>=access && (code>>24)<=cleanup)
        return fail(static_cast<Step>(code>>24),code&0xffffff);
    return fail(access,code);
}
bool install(bool updating) {
    if (updating) {
        if (!installed() || !matches(HKEY_CURRENT_USER,uninstall,0,L"UninstallString",L"\""+dir+files[4]+L"\" /uninstall"))
            return fail(check,ERROR_INVALID_DATA);
        if (!startup::configure(L"",false)) return fail(scheduler,startup::error);
        if (!elevated(true,true)) {
            if (step!=rollback && !startup::configure(dir+files[0],true)) return fail(scheduler,startup::error);
            return false;
        }
    } else if (!elevated(true)) return false;
    bool metadata=value(HKEY_CURRENT_USER,uninstall,0,L"DisplayName",L"Retongue 0.0.4 (Windows)")
        && value(HKEY_CURRENT_USER,uninstall,0,L"DisplayVersion",L"0.0.4")
        && value(HKEY_CURRENT_USER,uninstall,0,L"UninstallString",L"\""+dir+files[4]+L"\" /uninstall");
    bool enabled=enable(true);
    if (!startup::configure(dir+files[0],true)) fail(scheduler,startup::error);
    else if (!metadata) fail(registration,ERROR_WRITE_FAULT);
    else if (!enabled) fail(activation,ERROR_GEN_FAILURE);
    else return true;
    if (!updating) {
        auto where=step;
        auto code=errorCode;
        enable(false);
        startup::configure(L"",false);
        if (elevated(false)) erase(HKEY_CURRENT_USER,uninstall,0);
        fail(where,code);
    }
    return false;
}
bool removeUser() {
    if (!startup::configure(L"",false)) return fail(scheduler,startup::error);
    enable(false);
    if (!elevated(false)) {
        enable(true);
        startup::configure(dir+files[0],true);
        return false;
    }
    bool removedLink=settingsLink(false);
    settings::eraseSettings();
    auto rc=RegDeleteTreeW(HKEY_CURRENT_USER,L"Software\\Microsoft\\CTF\\TIP\\{732AAE7A-D2F6-42A7-A2B5-363DDF2A0E58}");
    return (!rc || rc==ERROR_FILE_NOT_FOUND || rc==ERROR_PATH_NOT_FOUND) && erase(HKEY_CURRENT_USER,uninstall,0) && removedLink;
}
}
int WINAPI wWinMain(HINSTANCE,HINSTANCE,PWSTR args,int) try {
    bool quiet=wcsstr(args,L"/silent")!=nullptr;
    auto show=[quiet](LPCWSTR text,UINT mode=MB_OK|MB_ICONINFORMATION) {
        if(quiet)return IDOK;
        MSGBOXPARAMSW box{};
        box.cbSize=sizeof(box);
        box.hInstance=GetModuleHandleW(nullptr);
        box.lpszText=text;
        box.lpszCaption=L"Retongue 0.0.4 · Windows 测试版";
        box.dwStyle=(mode & ~MB_ICONMASK)|MB_USERICON;
        box.lpszIcon=MAKEINTRESOURCEW(IDI_RETONGUE);
        return MessageBoxIndirectW(&box);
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
#ifdef W0_TEST_SERVER
    failProfile=wcsstr(args,L"/fail-profile")!=nullptr;
    if(!wcscmp(args,L"/verify-link")) {
        bool valid=settingsLink(true,true);
        CoUninitialize();
        return valid?0:20;
    }
#endif
    bool upgrading=!wcscmp(args,L"/upgrade");
    if (upgrading || !wcscmp(args,L"/register") || !wcscmp(args,L"/remove")) {
        if (!IsUserAnAdmin()) return ERROR_ACCESS_DENIED;
        if (!(upgrading ? upgrade() : machine(!wcscmp(args,L"/register"))))
            return static_cast<int>((step<<24)|(errorCode&0xffffff));
        return pending ? 3010 : 0;
    }
    bool uninstalling=wcsstr(args,L"/uninstall")!=nullptr;
    bool updating=GetFileAttributesW(dir.substr(0,dir.size()-1).c_str())!=INVALID_FILE_ATTRIBUTES;
    if (show(uninstalling? L"卸载 Retongue 测试版？正在使用的应用会保持打开。":
            updating ? L"更新 Retongue 输入法？\n\n请先切到其他输入法。安装期间将短暂停止 Retongue 并在本机生成词表。原有设置将保留。" :
            L"安装 Retongue 输入法测试版？\n\n本地生成拼音和粤拼词表，安装期间请稍候。未配置云端服务时可以离线打字。\n安装需要管理员确认，日常运行使用普通用户权限。",
            MB_OKCANCEL|MB_ICONQUESTION)!=IDOK) return ERROR_CANCELLED;
    if (!(uninstalling? removeUser():install(updating))) {
        show(failure().c_str(),MB_ICONERROR);
        return 5;
    }
    if(uninstalling)show(pending?L"已取消注册。重启电脑后将删除使用中的文件。":L"卸载完成。");
    else {
        bool linked=settingsLink(true);
        wstring text=updating?L"更新完成。原有设置已保留。":L"安装完成。可以直接离线打字。";
        if(pending)text+=L"请保存工作并重启电脑以加载新版本。";
        else if(updating)text+=L"请重新打开正在使用输入法的应用。";
        text+=L"\n按 Win + 空格选择 Retongue。如果图标没更新，请注销一次。";
        text+=linked?L"\n\n以后可在开始菜单打开「Retongue 设置」，选择语言、翻译服务和场景。":
                     L"\n\n未能添加开始菜单入口。可在此打开设置，或稍后重新运行安装程序修复。";
        if(!quiet) {
            auto result=DialogBoxParamW(GetModuleHandleW(nullptr),MAKEINTRESOURCEW(105),nullptr,
                                        finishDialog,reinterpret_cast<LPARAM>(text.c_str()));
            if(result==-1)result=show((text+L"\n\n现在打开设置吗？").c_str(),MB_YESNO|MB_ICONINFORMATION);
            if(result==IDOK || result==IDYES)launcher::show((dir+files[0]).c_str());
        }
    }
    CoUninitialize();
    return pending ? 3010 : 0;
} catch (...) { return 6; }
