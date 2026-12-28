#include "../Composition.h"
#include <cassert>
#include <iostream>
int main() {
    using namespace w0;
    State a{}, b{};
    assert(!a.step(13) && !a.step(32) && !a.step(0xffff));
    for (auto ch : std::string("nihao")) assert(a.step(ch));
    assert(a.text == u"nihao");
    assert(b.step('x') && b.text == u"x");
    assert(a.step(32) && a.text == u"你好（测试）");
    assert(a.step(13) && a.done && a.text == u"你好（测试）");
    assert(!a.step(13) && b.step(8) && b.done && b.text.empty());
    State c{};
    for (int i=0;i<1000;i++) assert(c.step('z'));
    assert(c.text == std::u16string(1000,u'z'));
    assert(c.step(27) && c.done && c.text.empty());
    std::cout << "W0 composition OK\n";
}
