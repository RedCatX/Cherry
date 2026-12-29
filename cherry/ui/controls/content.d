module cherry.ui.controls.content;

import cherry.ui.element;
import cherry.ui.controls.control;

class ContentControl : Control
{
    @property inout(Element) content() inout
    {
        return _content;
    }

    @property void content(Element value) 
    {
        _content = value;
    }

private:
    Element _content;
}
