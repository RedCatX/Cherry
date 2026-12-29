module cherry.ui.controls.panel;

import cherry.ui.element;

class Panel : Element
{
    this() 
    { 
        _children = new Elements(this); 
    }

    @property inout(Elements) children() inout pure @safe nothrow
    { 
        return _children; 
    }

private:
    Elements _children;
}