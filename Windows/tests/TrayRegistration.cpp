#include "../TrayRegistration.h"
#include <cassert>

int main() {
    TrayRegistration registration;
    int adds=0,changes=0;
    auto tick=[&](bool addOK,bool changeOK) {
        registration.ensure([&]{++adds;return addOK;},[&]{++changes;return changeOK;});
    };
    tick(false,false); // Explorer not ready at logon.
    tick(true,false);
    tick(true,true);
    assert(adds==2 && changes==1);
    registration.reset(); // TaskbarCreated after shell restart.
    tick(false,true); // Icon already present.
    tick(true,true);
    assert(adds==3 && changes==2);
    registration.reset();
    tick(false,false);
    tick(false,false);
    tick(true,false);
    assert(adds==6 && changes==4);
}
