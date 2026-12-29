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

// A non-empty title bar alone is not evidence that the controls were rendered.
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
}

// Test dialogs only. Never read the desktop or a different process's window.
inline bool captureSettings(HWND w,const wchar_t* name) {
    if(!name || !*name || wcspbrk(name,L"/\\:") ||
       GetWindowThreadProcessId(w,nullptr)!=GetCurrentThreadId()) return false;
    HWND key=GetDlgItem(w,210);
    if(key && GetWindowTextLengthW(key) && !SendMessageW(key,EM_GETPASSWORDCHAR,0,0)) return false;
    if(!CreateDirectoryW(L"shots",nullptr) && GetLastError()!=ERROR_ALREADY_EXISTS) return false;
    const auto path=std::wstring(L"shots\\")+name+L".png";
    RECT r{};
    if(!GetWindowRect(w,&r)) return false;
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
        RedrawWindow(w,nullptr,nullptr,RDW_INVALIDATE|RDW_ALLCHILDREN|RDW_ERASE|RDW_UPDATENOW);
        PatBlt(dc,0,0,width,height,WHITENESS);
        BOOL printed=PrintWindow(w,dc,PW_RENDERFULLCONTENT);
        GdiFlush();
        if(!printed || !settingsShots::hasContent(pixels,width,height)) {
            PatBlt(dc,0,0,width,height,WHITENESS);
            SendMessageW(w,WM_PRINT,reinterpret_cast<WPARAM>(dc),
                         PRF_NONCLIENT|PRF_CLIENT|PRF_ERASEBKGND|PRF_CHILDREN);
            GdiFlush();
        }
        if(settingsShots::hasContent(pixels,width,height)) {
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
