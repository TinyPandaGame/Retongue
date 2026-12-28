#pragma once
#include <string>

namespace w0 {
struct State {
    std::u16string text;
    bool done = false;

    bool step(unsigned key) {
        if (done) return false;
        if (key >= 'a' && key <= 'z') {
            if (text.size() == 1024) return false;
            text += static_cast<char16_t>(key);
            return true;
        }
        if (text.empty()) return false;
        switch (key) {
        case 32: text = u"你好（测试）"; break;
        case 8: text.pop_back(); done = text.empty(); break;
        case 27: text.clear(); done = true; break;
        case 13: done = true; break;
        default: return false;
        }
        return true;
    }
};
}
