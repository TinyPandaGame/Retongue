#include "Client.h"
#include <cassert>
#include <cstdio>
#include "Sandbox.h"
int main(int argc,char**) {
    DWORD isolated{},size{};
    assert(GetTokenInformation(GetCurrentProcessToken(),TokenIsAppContainer,&isolated,sizeof(isolated),&size));
    assert((argc>1)==(isolated!=0));
    W0Reply reply{};
    Request r{};
    auto rc=exchangeLocal(r,reply);
    printf("RPC %zu-bit: %lu\n",sizeof(void*)*8,rc);
    if (rc) return static_cast<int>(rc);
    r.version=9;
    assert(exchangeLocal(r,reply)==ERROR_REVISION_MISMATCH);
    r={2,1,2,1,500,1};
    assert(exchangeLocal(r,reply)==ERROR_INVALID_DATA);
    r.count=40000;
    assert(exchangeLocal(r,reply)!=0);
    r={2,1,2,1,'a',1};
    assert(exchangeLocal(r,reply)==0 && reply.length==1);
    auto other=r;
    other.first=3;
    other.key='b';
    assert(exchangeLocal(other,reply)==0 && reply.length==1 && reply.text[0]=='b');
    r.serial++;
    r.key=259;
    assert(exchangeLocal(r,reply)==0 && reply.finished && reply.text[0]=='a');
    assert(exchangeLocal(r,reply)!=0);
    other.serial++;
    other.key=discard;
    assert(exchangeLocal(other,reply)==0);
    puts("RPC invalid, size, version and context tests OK");
    return isolated ? 0 : sandbox();
}
