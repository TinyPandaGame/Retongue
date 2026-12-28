// Windows x64 ABI for the portable probe build. The CI also compiles against
// Windows SDK declarations and runs the identical request/response test.
#pragma once
#ifdef PROBE_PORTABLE
using RPC_STATUS = long;
using RPC_WSTR = unsigned short*;
using RPC_BINDING_HANDLE = void*;
using RPC_IF_HANDLE = void*;
struct UUID { DWORD Data1; WORD Data2, Data3; BYTE Data4[8]; };
struct RPC_SYNTAX_IDENTIFIER { UUID SyntaxGUID; struct { WORD MajorVersion, MinorVersion; } SyntaxVersion; };
struct RPC_MESSAGE {
    void* Handle;
    DWORD DataRepresentation;
    void* Buffer;
    unsigned BufferLength, ProcNum;
    RPC_SYNTAX_IDENTIFIER* TransferSyntax;
    void *RpcInterfaceInformation, *ReservedForRuntime, *ManagerEpv, *ImportContext;
    DWORD RpcFlags;
};
using RPC_DISPATCH_FUNCTION = void(*)(RPC_MESSAGE*);
struct RPC_DISPATCH_TABLE { unsigned DispatchTableCount; RPC_DISPATCH_FUNCTION* DispatchTable; SIZE_T Reserved; };
struct RPC_SERVER_INTERFACE {
    unsigned Length;
    RPC_SYNTAX_IDENTIFIER InterfaceId, TransferSyntax;
    RPC_DISPATCH_TABLE* DispatchTable;
    unsigned RpcProtseqEndpointCount;
    void *RpcProtseqEndpoint, *DefaultManagerEpv;
    const void* InterpreterInfo;
    unsigned Flags;
};
using RPC_CLIENT_INTERFACE = RPC_SERVER_INTERFACE;
struct RPC_CALL_ATTRIBUTES_V2_W {
    unsigned Version;
    DWORD Flags;
    BYTE unused[56];
    HANDLE ClientPID;
    BYTE tail[40];
};
constexpr DWORD RPC_QUERY_CLIENT_PID = 0x10, RPC_IF_ALLOW_LOCAL_ONLY = 0x20;
constexpr DWORD RPC_C_AUTHN_LEVEL_PKT_PRIVACY = 6, RPC_C_AUTHN_WINNT = 10, RPC_C_AUTHZ_NONE = 0;
constexpr DWORD CREATE_SUSPENDED = 4;
struct LARGE_INTEGER { long long QuadPart; };
IMPORT BOOL QueryPerformanceCounter(LARGE_INTEGER*);
IMPORT BOOL QueryPerformanceFrequency(LARGE_INTEGER*);
IMPORT DWORD ResumeThread(HANDLE);
IMPORT RPC_STATUS RpcServerInqCallAttributesW(void*,void*);
IMPORT RPC_STATUS RpcServerUseProtseqEpW(RPC_WSTR,unsigned,RPC_WSTR,void*);
IMPORT RPC_STATUS RpcServerRegisterIf3(void*,UUID*,void*,unsigned,unsigned,unsigned,void*,void*);
IMPORT RPC_STATUS RpcServerListen(unsigned,unsigned,unsigned);
IMPORT RPC_STATUS RpcMgmtStopServerListening(void*);
IMPORT RPC_STATUS RpcServerUnregisterIf(void*,UUID*,unsigned);
IMPORT RPC_STATUS RpcStringBindingComposeW(RPC_WSTR,RPC_WSTR,RPC_WSTR,RPC_WSTR,RPC_WSTR,RPC_WSTR*);
IMPORT RPC_STATUS RpcBindingFromStringBindingW(RPC_WSTR,void**);
IMPORT RPC_STATUS RpcBindingSetAuthInfoW(void*,RPC_WSTR,DWORD,DWORD,void*,DWORD);
IMPORT RPC_STATUS RpcStringFreeW(RPC_WSTR*);
IMPORT RPC_STATUS RpcBindingFree(void**);
IMPORT RPC_STATUS I_RpcGetBuffer(RPC_MESSAGE*);
IMPORT RPC_STATUS I_RpcSendReceive(RPC_MESSAGE*);
IMPORT RPC_STATUS I_RpcFreeBuffer(RPC_MESSAGE*);
IMPORT void RpcRaiseException(RPC_STATUS);
extern "C" long _InterlockedExchange(long volatile*, long);
extern "C" long _InterlockedCompareExchange(long volatile*,long,long);
#else
#include <rpc.h>
#include <rpcdcep.h>
#include <rpcasync.h>
#include <intrin.h>
#endif
static_assert(sizeof(RPC_MESSAGE)==80 && sizeof(RPC_SERVER_INTERFACE)==96 &&
              sizeof(RPC_CLIENT_INTERFACE)==96 && sizeof(RPC_CALL_ATTRIBUTES_V2_W)==112);
static_assert(RPC_QUERY_CLIENT_PID==0x10 && RPC_IF_ALLOW_LOCAL_ONLY==0x20);
