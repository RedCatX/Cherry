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

    // What the markup gives a name to.
    RadioButton fluent, aero, system, light, dark;

    this()
	{
        model = new AppModel;

        initializeComponents();

        // Set *after* the markup ran, so the title on screen can only be right
        // if the binding is carrying it.
        model.caption = "Simple App with JUICE";
        assert (mainWnd is this);

        // One theme for all windows, and it can be another one at any time.  What is
        // not chosen here is what every program starts with: FluentTheme, as light or
        // dark as Windows is.
        fluent.onClick ~= (Element sender, RoutedEventArgs args) { Theme.current = new FluentTheme; };
        aero.onClick ~= (Element sender, RoutedEventArgs args) { Theme.current = new AeroTheme; };

        system.onClick ~= (Element sender, RoutedEventArgs args) { Theme.mode = ThemeMode.system; };
        light.onClick ~= (Element sender, RoutedEventArgs args) { Theme.mode = ThemeMode.light; };
        dark.onClick ~= (Element sender, RoutedEventArgs args) { Theme.mode = ThemeMode.dark; };
	}

    void initializeComponents()
    {
        mixin(LoadComponents!("mainwin.juice"));
    }
}
