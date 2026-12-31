#pragma once
#include "../PanelAnchor.h"
inline bool anchorChecks() {
    struct Box {long left,top,right,bottom;};
    PanelAnchor<Box> anchor;
    Box view{-900,100,-100,600}, caret{-500,300,-500,322};
    Box box=anchor.resolve(view,{},caret);
    if(box.left!=-500 || box.bottom!=322)return false;
    box=anchor.resolve(view,{0,0,1,20},{});
    if(box.left!=-500)return false;
    box=anchor.resolve({100,200,900,700},{},{});
    if(box.left!=500 || box.top!=400)return false;
    box=anchor.resolve(view,{-800,150,-800,172},caret);
    if(box.left!=-800)return false;
    anchor={};
    box=anchor.resolve(view,{0,0,0,0},{});
    if(box.left!=view.left || box.top!=view.top)return false;
    return !anchor.valid(anchor.resolve({},{},{}));
}
