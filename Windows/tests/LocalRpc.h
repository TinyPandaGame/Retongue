// Included by the diagnostic host only. A single fixed-width RPC method, no
// pointers on the wire, no endpoint mapper and no remote transports. Keep the
// diagnostic interface separate from any future production IDL.
constexpr DWORD bindFailure = 0x10000, authFailure = 0x20000, callFailure = 0x30000;
constexpr DWORD invalidToken = 0x40000, denied = 0x50000, badReply = 0x60000;
constexpr unsigned samples = 100;
constexpr DWORD ping = 0x57503031, pong = 0x57503032;
constexpr RPC_SYNTAX_IDENTIFIER interfaceId = {
    {0x20d7b621,0x378e,0x48ef,{0x87,0xa2,0x19,0xdd,0xbd,0x61,0x56,0x6c}},{1,0}};
constexpr RPC_SYNTAX_IDENTIFIER ndr = {
    {0x8a885d04,0x1ceb,0x11c9,{0x9f,0xe8,0x08,0x00,0x2b,0x10,0x48,0x60}},{2,0}};
struct Stats { DWORD first, p50, p95, largest; };
struct Payload { DWORD tag, seq; Stats stats; };
static_assert(sizeof(Payload) == 24);
struct ExchangeState {
    volatile long pid, next, rejected, checkError;
    Stats results;
} connection;
Stats timings[2];
DWORD isolation = untested;
RPC_SERVER_INTERFACE serverIf;
RPC_CLIENT_INTERFACE clientIf;
Text endpoint;

long readAtomic(volatile long* v) { return _InterlockedCompareExchange(v,0,0); }
RPC_WSTR wide(const wchar_t* str) {
    return reinterpret_cast<RPC_WSTR>(const_cast<wchar_t*>(str));
}
void dispatch(RPC_MESSAGE* m) {
    if (!m || m->ProcNum != 0 || !m->Buffer || m->BufferLength != sizeof(Payload)) {
        RpcRaiseException(ERROR_INVALID_DATA);
        return;
    }
    RPC_CALL_ATTRIBUTES_V2_W attrs{};
    attrs.Version = 2;
    attrs.Flags = RPC_QUERY_CLIENT_PID;
    RPC_STATUS check = RpcServerInqCallAttributesW(nullptr, &attrs);
    const long pid = readAtomic(&connection.pid);
    const auto caller = reinterpret_cast<SIZE_T>(attrs.ClientPID);
    auto request = *static_cast<Payload*>(m->Buffer);
    DWORD tag = 0;
    if (check || !caller) {
        _InterlockedExchange(&connection.checkError, check ? check : ERROR_INVALID_DATA);
    } else if (!pid || caller != static_cast<DWORD>(pid)) {
        _InterlockedExchange(&connection.rejected, 1);
    } else if (request.tag == ping && request.seq <= samples + 1 &&
               _InterlockedCompareExchange(&connection.next, static_cast<long>(request.seq+1),
                                           static_cast<long>(request.seq)) == static_cast<long>(request.seq)) {
        if (request.seq == samples + 1) connection.results = request.stats;
        tag = pong;
    }
    m->BufferLength = sizeof(Payload);
    RPC_STATUS rc = I_RpcGetBuffer(m);
    if (rc) { RpcRaiseException(rc); return; }
    *static_cast<Payload*>(m->Buffer) = {tag, request.seq, {}};
}
RPC_DISPATCH_FUNCTION functions[] = {dispatch};
RPC_DISPATCH_TABLE table{1, functions, 0};
struct Service {
    bool registered = false, listening = false;
    DWORD start(const wchar_t* id, PSECURITY_DESCRIPTOR acl) {
        endpoint.add(L"Retongue.W0.RPC.").add(id);
        stage = L"创建本地 RPC 端点";
        RPC_STATUS rc = RpcServerUseProtseqEpW(wide(L"ncalrpc"), 4, wide(endpoint.value), acl);
        if (rc) return rc;
        stage = L"注册 RPC 接口";
        serverIf.Length = sizeof(serverIf);
        serverIf.InterfaceId = interfaceId;
        serverIf.TransferSyntax = ndr;
        serverIf.DispatchTable = &table;
        rc = RpcServerRegisterIf3(&serverIf, nullptr, nullptr, RPC_IF_ALLOW_LOCAL_ONLY,
                                  4, sizeof(Payload), nullptr, acl);
        if (rc) return rc;
        registered = true;
        stage = L"监听本地 RPC";
        rc = RpcServerListen(1, 4, 1);
        listening = !rc;
        return rc;
    }
    ~Service() {
        if (listening) RpcMgmtStopServerListening(nullptr);
        if (registered) RpcServerUnregisterIf(&serverIf, nullptr, 1);
    }
};
struct Binding {
    RPC_BINDING_HANDLE h = nullptr;
    ~Binding() { if (h) RpcBindingFree(&h); }
    DWORD connect(const wchar_t* id) {
        endpoint.add(L"Retongue.W0.RPC.").add(id);
        RPC_WSTR address = nullptr;
        RPC_STATUS rc = RpcStringBindingComposeW(nullptr, wide(L"ncalrpc"), nullptr,
                                                 wide(endpoint.value), nullptr, &address);
        if (rc) return bindFailure | (rc & 65535);
        rc = RpcBindingFromStringBindingW(address, &h);
        RpcStringFreeW(&address);
        if (rc) return bindFailure | (rc & 65535);
        rc = RpcBindingSetAuthInfoW(h, nullptr, RPC_C_AUTHN_LEVEL_PKT_PRIVACY,
                                    RPC_C_AUTHN_WINNT, nullptr, RPC_C_AUTHZ_NONE);
        return rc ? authFailure | (rc & 65535) : 0;
    }
    DWORD roundTrip(DWORD seq, Stats stats) {
        RPC_MESSAGE msg{};
        msg.Handle = h;
        msg.DataRepresentation = 0x10; // little-endian NDR
        msg.ProcNum = 0x8000; // operation zero, RPC_FLAGS_VALID_BIT
        msg.RpcInterfaceInformation = &clientIf;
        msg.BufferLength = sizeof(Payload);
        RPC_STATUS rc = I_RpcGetBuffer(&msg);
        if (rc) return callFailure | (rc & 65535);
        *static_cast<Payload*>(msg.Buffer) = {ping, seq, stats};
        rc = I_RpcSendReceive(&msg);
        if (rc) return callFailure | (rc & 65535);
        DWORD result = badReply;
        if (msg.Buffer && msg.BufferLength == sizeof(Payload)) {
            auto reply = *static_cast<Payload*>(msg.Buffer);
            if (reply.seq == seq && reply.tag == pong) result = 0;
            if (reply.seq == seq && reply.tag == 0) result = denied;
        }
        I_RpcFreeBuffer(&msg);
        return result;
    }
};
DWORD measurements[samples];
DWORD probe(const wchar_t* id) {
    clientIf.Length = sizeof(clientIf);
    clientIf.InterfaceId = interfaceId;
    clientIf.TransferSyntax = ndr;
    Binding b;
    DWORD rc = b.connect(id);
    if (rc) return rc;
    LARGE_INTEGER freq, a, z;
    if (!QueryPerformanceFrequency(&freq) || freq.QuadPart <= 0) return ERROR_INVALID_DATA;
    Stats stats{};
    for (unsigned i = 0; i <= samples; ++i) {
        QueryPerformanceCounter(&a);
        rc = b.roundTrip(i, {});
        QueryPerformanceCounter(&z);
        if (rc) return rc;
        auto us = static_cast<DWORD>(((z.QuadPart - a.QuadPart) * 1000000 + freq.QuadPart/2) / freq.QuadPart);
        if (!i) { stats.first = us; continue; }
        unsigned j = i - 1;
        while (j && measurements[j-1] > us) { measurements[j] = measurements[j-1]; --j; }
        measurements[j] = us;
    }
    stats.p50 = (measurements[49] + measurements[50] + 1) / 2;
    stats.p95 = measurements[94];
    stats.largest = measurements[99];
    return b.roundTrip(samples+1, stats);
}
// Wait only for our own disposable client. Never block an input or TSF thread.
DWORD exchange(PROCESS_INFORMATION& pi, bool isolated, bool negative) {
    _InterlockedExchange(&connection.next, 0);
    _InterlockedExchange(&connection.rejected, 0);
    _InterlockedExchange(&connection.checkError, 0);
    _InterlockedExchange(&connection.pid, negative ? 0 : static_cast<long>(pi.dwProcessId));
    DWORD code = 0;
    if (ResumeThread(pi.hThread) == 0xffffffff) code = GetLastError();
    else {
        DWORD wait = WaitForSingleObject(pi.hProcess, 5000);
        if (wait == WAIT_TIMEOUT) code = ERROR_TIMEOUT;
        else if (wait != WAIT_OBJECT_0 || !GetExitCodeProcess(pi.hProcess, &code)) code = GetLastError();
    }
    _InterlockedExchange(&connection.pid, 0);
    if (long error = readAtomic(&connection.checkError)) return authFailure | (error & 65535);
    if (negative) {
        if (code == denied && readAtomic(&connection.rejected) && !readAtomic(&connection.next)) return 0;
        return code ? code : ERROR_INVALID_DATA;
    }
    if (code) return code;
    if (readAtomic(&connection.next) != samples+2) return badReply;
    timings[isolated ? 1 : 0] = connection.results;
    return 0;
}
void showStats(const Stats& s) {
    display.add(L"\n首发 ").number(s.first).add(L"   中位 ").number(s.p50)
        .add(L"   P95 ").number(s.p95).add(L"   最慢 ").number(s.largest);
    if (s.first > 50000 || s.largest > 50000) display.add(L"  （超过 50 ms）");
}
