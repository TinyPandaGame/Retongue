#pragma once

// Keep screen coordinates signed. A collapsed TSF range can have zero width.
template<class Box> struct PanelAnchor {
    Box last{}, previousView{};
    static bool valid(Box b) { return b.bottom>b.top && b.right>=b.left; }
    Box resolve(Box view,Box text,Box caret) {
        auto inside=[&](Box b) {
            return valid(b) && (!valid(view) || (b.left>=view.left && b.left<=view.right
                && b.top<view.bottom && b.bottom>view.top));
        };
        if(inside(text) || inside(caret)) {
            previousView=view;
            last=inside(text)?text:caret;
            return last;
        }
        Box moved=last;
        if(valid(previousView) && valid(view)) {
            long dx=view.left-previousView.left,dy=view.top-previousView.top;
            moved.left+=dx;moved.right+=dx;moved.top+=dy;moved.bottom+=dy;
        }
        if(inside(moved))return moved;
        if(!valid(view))return {};
        return {view.left,view.top,view.left,view.top+1};
    }
};
