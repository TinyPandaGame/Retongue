#include "Client.h"
#include <cassert>
#include <cstdio>
int main() {
    W0Reply reply{};
    Request r{};
    auto rc=exchangeLocal(r,reply);
    printf("RPC %zu-bit: %lu\n",sizeof(void*)*8,rc);
    if (rc) return 1;
    r.version=9;
    assert(exchangeLocal(r,reply)==ERROR_REVISION_MISMATCH);
    r={1,1,2,1,500,1};
    assert(exchangeLocal(r,reply)==ERROR_INVALID_DATA);
    r.count=40000;
    assert(exchangeLocal(r,reply)!=0);
    r={1,1,2,1,'a',1};
    assert(exchangeLocal(r,reply)==0 && reply.length==1);
    auto other=r;
    other.first=3;
    other.key='b';
    assert(exchangeLocal(other,reply)==0 && reply.length==1 && reply.text[0]=='b');
    r.serial++;
    r.key=13;
    assert(exchangeLocal(r,reply)==0 && reply.finished && reply.text[0]=='a');
    assert(exchangeLocal(r,reply)!=0);
    other.serial++;
    other.key=discard;
    assert(exchangeLocal(other,reply)==0);
    puts("RPC invalid, size, version and context tests OK");
}
