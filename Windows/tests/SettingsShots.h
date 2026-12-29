#pragma once
#include <wincodec.h>
#include <wrl/client.h>
#include <string>

#pragma comment(lib,"windowscodecs.lib")
#pragma comment(lib,"ole32.lib")
#pragma comment(lib,"gdi32.lib")
#pragma comment(lib,"user32.lib")

namespace settingsShots {
inline bool save(const wchar_t* path,UINT width,UINT height,BYTE* pixels) {
    using Microsoft::WRL::ComPtr;
    ComPtr<IWICImagingFactory> factory;
    ComPtr<IWICStream> stream;
    ComPtr<IWICBitmapEncoder> encoder;
    ComPtr<IWICBitmapFrameEncode> frame;
    WICPixelFormatGUID format=GUID_WICPixelFormat32bppBGRA;
    return SUCCEEDED(CoCreateInstance(CLSID_WICImagingFactory,nullptr,CLSCTX_INPROC_SERVER,
                                       IID_PPV_ARGS(&factory)))
        && SUCCEEDED(factory->CreateStream(&stream))
        && SUCCEEDED(stream->InitializeFromFilename(path,GENERIC_WRITE))
        && SUCCEEDED(factory->CreateEncoder(GUID_ContainerFormatPng,nullptr,&encoder))
        && SUCCEEDED(encoder->Initialize(stream.Get(),WICBitmapEncoderNoCache))
        && SUCCEEDED(encoder->CreateNewFrame(&frame,nullptr))
        && SUCCEEDED(frame->Initialize(nullptr))
        && SUCCEEDED(frame->SetSize(width,height))
        && SUCCEEDED(frame->SetPixelFormat(&format)) && IsEqualGUID(format,GUID_WICPixelFormat32bppBGRA)
        && SUCCEEDED(frame->WritePixels(height,width*4,width*height*4,pixels))
        && SUCCEEDED(frame->Commit()) && SUCCEEDED(encoder->Commit());
}

// Reject blank images, including an unpainted background.
inline bool hasContent(const BYTE* pixels,int width,int height) {
    int edges=0;
    for(int y=height/5;y<height*9/10;++y) {
        for(int x=width/10;x<width*9/10;++x) {
            auto p=pixels+4*(y*width+x);
            int delta=int(p[1])-int(p[5]);
            if((delta>48 || delta< -48) && ++edges>150) return true;
        }
    }
    return false;
}

constexpr LPARAM fullPrint=PRF_NONCLIENT|PRF_CLIENT|PRF_ERASEBKGND|PRF_CHILDREN;

inline bool printClient(HWND w,HDC dc) {
    // WM_PRINT places children relative to the frame even when PRF_NONCLIENT is omitted.
    int saved=SaveDC(dc);
    if(!saved)return false;
    SendMessageW(w,WM_PRINT,reinterpret_cast<WPARAM>(dc),PRF_CLIENT|PRF_ERASEBKGND);
    RestoreDC(dc,saved);
    HWND first=GetWindow(w,GW_CHILD);
    if(!first)return false;
    for(HWND child=GetWindow(first,GW_HWNDLAST);child;child=GetWindow(child,GW_HWNDPREV)) {
        if(!IsWindowVisible(child))continue;
        RECT bounds{};
        if(!GetWindowRect(child,&bounds))return false;
        MapWindowPoints(nullptr,w,reinterpret_cast<POINT*>(&bounds),2);
        saved=SaveDC(dc);
        if(!saved)return false;
        IntersectClipRect(dc,bounds.left,bounds.top,bounds.right,bounds.bottom);
        SetViewportOrgEx(dc,bounds.left,bounds.top,nullptr);
        SendMessageW(child,WM_PRINT,reinterpret_cast<WPARAM>(dc),fullPrint);
        RestoreDC(dc,saved);
    }
    return true;
}

inline bool render(HWND w,const std::wstring& path,bool frame) {
    RECT r{};
    if(!(frame?GetWindowRect(w,&r):GetClientRect(w,&r))) return false;
    const int width=r.right-r.left,height=r.bottom-r.top;
    if(width<64 || height<64 || width>4096 || height>4096) return false;
    BITMAPINFO info{};
    info.bmiHeader.biSize=sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth=width;
    info.bmiHeader.biHeight=-height;
    info.bmiHeader.biPlanes=1;
    info.bmiHeader.biBitCount=32;
    HDC dc=CreateCompatibleDC(nullptr);
    if(!dc) return false;
    void* bits=nullptr;
    HBITMAP image=CreateDIBSection(dc,&info,DIB_RGB_COLORS,&bits,nullptr,0);
    HGDIOBJ previous=image?SelectObject(dc,image):nullptr;
    bool ok=false;
    if(previous && bits) {
        auto pixels=static_cast<BYTE*>(bits);
        // Render directly to the DIB. The CI desktop can be smaller than the dialog.
        PatBlt(dc,0,0,width,height,WHITENESS);
        bool rendered=true;
        if(frame)SendMessageW(w,WM_PRINT,reinterpret_cast<WPARAM>(dc),fullPrint);
        else rendered=printClient(w,dc);
        GdiFlush();
        if(rendered && hasContent(pixels,width,height)) {
            // GDI leaves the alpha byte undefined. The captured window is opaque.
            for(int i=3;i<width*height*4;i+=4) pixels[i]=255;
            HRESULT init=CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED);
            if(SUCCEEDED(init) || init==RPC_E_CHANGED_MODE)
                ok=settingsShots::save(path.c_str(),static_cast<UINT>(width),static_cast<UINT>(height),pixels);
            if(SUCCEEDED(init)) CoUninitialize();
        }
        SelectObject(dc,previous);
    }
    if(image) DeleteObject(image);
    DeleteDC(dc);
    return ok;
}
}

// Test dialogs only. Never read the desktop or a different process's window.
inline bool captureSettings(HWND w,const wchar_t* name) {
    if(!name || !*name || wcspbrk(name,L"/\\:") ||
       GetWindowThreadProcessId(w,nullptr)!=GetCurrentThreadId()) return false;
    HWND key=GetDlgItem(w,210);
    if(key && GetWindowTextLengthW(key) && !SendMessageW(key,EM_GETPASSWORDCHAR,0,0)) return false;
    if(!CreateDirectoryW(L"shots",nullptr) && GetLastError()!=ERROR_ALREADY_EXISTS) return false;
    const auto path=std::wstring(L"shots\\")+name;
    bool client=settingsShots::render(w,path+L".png",false);
    bool frame=settingsShots::render(w,path+L"-frame.png",true);
    return client || frame;
}
