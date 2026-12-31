#pragma once
#include <wincred.h>
#include <array>
#include <string>
namespace settings {
using std::wstring;
constexpr auto path=L"Software\\Retongue\\Windows";
struct Provider {const wchar_t* name;const wchar_t* url;int format;const wchar_t* models[4];};
inline bool translationEnabled() {
    wchar_t value[2]{};
    DWORD size=sizeof(value);
    return RegGetValueW(HKEY_CURRENT_USER,path,L"translationEnabled",RRF_RT_REG_SZ,nullptr,value,&size)!=ERROR_SUCCESS
        || value[0]!=L'0';
}
constexpr Provider providers[]={
    {L"DeepSeek",L"https://api.deepseek.com/v1",0,{L"deepseek-flash",L"deepseek-v4-pro"}},
    {L"OpenAI",L"https://api.openai.com/v1",0,{L"gpt-4.1-mini",L"gpt-4.1-nano",L"gpt-4.1",L"gpt-5-mini"}},
    {L"Claude",L"https://api.anthropic.com/v1",2,{L"claude-haiku-4-5",L"claude-sonnet-4-6",L"claude-opus-4-6"}},
    {L"Gemini",L"https://generativelanguage.googleapis.com/v1beta",3,{L"gemini-3.1-flash-lite",L"gemini-3.5-flash"}},
    {L"Kimi",L"https://api.moonshot.cn/v1",0,{L"kimi-k3.1-pro",L"kimi-k2.6"}},
    {L"通义千问",L"https://dashscope.aliyuncs.com/compatible-mode/v1",0,{L"qwen-flash",L"qwen-plus",L"qwen3.5-flash"}},
    {L"GLM",L"https://open.bigmodel.cn/api/paas/v4",0,{L"glm-4.5-flash",L"glm-4.7-flash",L"glm-5.3-flash"}},
    {L"豆包",L"https://ark.cn-beijing.volces.com/api/v3",0,{L"doubao-seed-2-0-mini-260428",L"doubao-seed-2-0-lite-260428",L"doubao-seed-2-0-pro-260215"}},
    {L"硅基流动",L"https://api.siliconflow.cn/v1",0,{L"Qwen/Qwen3.8-27B",L"Qwen/Qwen3.6-27B"}},
    {L"OpenRouter",L"https://openrouter.ai/api/v1",0,{L"openai/gpt-4.1-mini",L"anthropic/claude-haiku-4.5"}},
    {L"自定义",L"",0,{L""}}
};
inline wstring target(unsigned p){return L"Retongue/Windows/"+std::to_wstring(p);}
inline void eraseSettings() {
    for(unsigned p=0;p<std::size(providers);++p) CredDeleteW(target(p).c_str(),CRED_TYPE_GENERIC,0);
    RegDeleteTreeW(HKEY_CURRENT_USER,path);
}
}
