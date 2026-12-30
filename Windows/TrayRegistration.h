#pragma once

class TrayRegistration {
    bool registered=false;
public:
    void reset() { registered=false; }
    template<class Add,class Modify>
    void ensure(Add add,Modify modify) {
        if (!registered) registered=add() || modify();
    }
};
