module mainwin;

import cherry.ui;
import cherry.core;

MainWindow mainWnd;

/**
 * What the window shows, as a plain class: no base, no property registry, and
 * no thread it has to be built on.  All Bindable adds is a change to announce.
 */
class AppModel
{
    mixin Bindable!(string, "caption");
}

class MainWindow : Window
{
    AppModel model;

    this()
	{
        model = new AppModel;

        initializeComponents();

        // Set *after* the markup ran, so the title on screen can only be right
        // if the binding is carrying it.
        model.caption = "Simple App with JUICE";
        assert (mainWnd is this);
	}

    void initializeComponents()
    {
        mixin(LoadComponents!("mainwin.juice"));
    }
}
