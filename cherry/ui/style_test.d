module cherry.ui.style_test;

/**
 * Styles, templates and states written in markup, on the controls there are.
 *
 * What the same things do is tested where they are: in style.d and templates.d
 * for the descriptions as such, in control_test.d for a control with a template.
 * Here it is about the notation, so every test is about something that could be
 * said wrong or taken wrong.
 */

version (unittest):

import cherry.core.binding : Bindable, bindProperty;
import cherry.core.juice.compiler : JuiceCompiler;
import cherry.core.obj : ValueOrigin;
import cherry.core.property : Property;
import cherry.core.rtti : getRtti;
import cherry.core.value : Value;
import cherry.platform.render : Color, Thickness;
import cherry.ui.controls;
import cherry.ui.element;
import cherry.ui.input : MouseButton;
import cherry.ui.media.brush : Brush, SolidColorBrush;
import cherry.ui.media.pen : Pen;
import cherry.ui.palette : Palette;
import cherry.ui.style;
import cherry.ui.styledelement : StyledElement;
import cherry.ui.templates;
import cherry.ui.testing : makeWindow;

private Color colorOf(const Brush brush)
{
    return (cast(const SolidColorBrush) brush).color;
}

/// Markup for something of its own, with a few things around to name in it.
private class Page : StackPanel
{
    Button    one, two;
    Style     base, derived;
    Template  look;
    Lamp      lamp, other;
    Paints    paints;

    enum small = 3.0f;

    void load(string markup, size_t line = __LINE__)()
    {
        mixin(JuiceCompiler.loadFromText(markup, "t.juice", line));
    }
}

/// Something plain to bind to.
private class Paints
{
    mixin Bindable!(Color, "tint",
                    Brush, "brush");
}

/// A control with what the buttons do not have: an object as a value, a list of
/// elements that are no property, and a keyword for a name.
private class Lamp : Control
{
    shared static this()
    {
        import cherry.core.property : PropertyMetadata;

        PropertyMetadata meta;
        meta.defaultValue = Value(1.0f);
        levelProperty = Property.register("level", getRtti!float(), getRtti!Lamp(), meta);
        meta.defaultValue = Value(cast(Shade) null);
        shadeProperty = Property.register("shade", getRtti!Shade(), getRtti!Lamp(), meta);
        meta.defaultValue = Value(false);
        defaultProperty = Property.register("default", getRtti!bool(), getRtti!Lamp(), meta);
    }

    static immutable(Property) levelProperty, shadeProperty, defaultProperty;

    @property float level() const { return getValue(levelProperty).get!float; }
    @property void level(float value) { setValue(levelProperty, Value(value)); }
    @property Shade shade() const { return getValue(shadeProperty).get!Shade; }
    @property void shade(Shade value) { setValue(shadeProperty, Value(value)); }
    @property bool default_() const { return getValue(defaultProperty).get!bool; }
    @property void default_(bool value) { setValue(defaultProperty, Value(value)); }
}

private class Shade : StyledElement
{
    shared static this()
    {
        import cherry.core.property : PropertyMetadata;

        PropertyMetadata meta;
        meta.defaultValue = Value(0.0f);
        depthProperty = Property.register("depth", getRtti!float(), getRtti!Shade(), meta);
    }

    static immutable(Property) depthProperty;

    @property float depth() const { return getValue(depthProperty).get!float; }
    @property void depth(float value) { setValue(depthProperty, Value(value)); }
}

/// A whole button in the way a theme will have it.
private class Toolbar : StackPanel
{
    Button one, two;
    Style  quiet;

    this()
    {
        mixin(JuiceCompiler.loadFromText(`Toolbar {
            styles: [
                Style => quiet {
                    target: Button,
                    background: "#eeeeee",
                    borderBrush: "#111111",
                    borderThickness: 1,
                    cornerRadius: 4,
                    padding: "11,5,11,6",
                    horizontalContentAlignment: "center",
                    template: Template {
                        State { when: @isMouseOver, border.background: "#ddeeff" }
                        State { when: @{ isPressed && border.isMouseOver },
                                border.background: "#99bbee", presenter.opacity: 0.5 }
                        State { when: @{ !isEnabled }, border.background: "#cccccc" }

                        Border => border {
                            background: @background,
                            borderBrush: @borderBrush,
                            borderThickness: @borderThickness,
                            cornerRadius: @cornerRadius,

                            ContentPresenter => presenter {
                                margin: @padding,
                                horizontalAlignment: @horizontalContentAlignment,
                                verticalAlignment: @verticalContentAlignment
                            }
                        }
                    }
                    State { when: @isDefault, borderThickness: 2 }
                }
            ],
            Button => one { content: "One" }
            Button => two { content: "Two", isDefault: true }
        }`, "t.juice", __LINE__));
    }
}

unittest
{
    auto w = makeWindow();
    auto bar = new Toolbar;
    w.window.content = bar;
    w.window.updateLayout();

    // Values and bindings, in the style and in the template.
    auto border = bar.one.part!Border("border");
    auto presenter = bar.one.part!ContentPresenter("presenter");

    assert(bar.one.style is null && bar.quiet.target is typeid(Button));
    assert(bar.one.borderThickness == Thickness(1) && bar.two.borderThickness == Thickness(2));
    assert(border.background.colorOf == Color.fromJuice("#eeeeee"));
    assert(border.background is bar.one.background, "it is the same brush, not one like it");
    assert(presenter.margin == Thickness(11, 5, 11, 6));
    assert(presenter.horizontalAlignment == HorizontalAlignment.center);

    // Each button has parts of its own.
    assert(bar.two.part!Border("border") !is border);
    assert(bar.two.part!Border("border").borderThickness == Thickness(2));

    // The states, which are written before the parts they are about.
    immutable x = 5, y = 5;
    w.platform.host.onMouseMove(x, y);
    assert(border.background.colorOf == Color.fromJuice("#ddeeff"));
    assert(bar.two.part!Border("border").background.colorOf == Color.fromJuice("#eeeeee"));

    w.platform.host.onMouseDown(MouseButton.left, x, y);
    assert(border.background.colorOf == Color.fromJuice("#99bbee") && presenter.opacity == 0.5f);

    w.platform.host.onMouseUp(MouseButton.left, x, y);
    assert(border.background.colorOf == Color.fromJuice("#ddeeff") && presenter.opacity == 1);

    bar.one.enabled = false;
    assert(border.background.colorOf == Color.fromJuice("#cccccc"));

    // And what the program says is stronger than the style, but not than nothing.
    bar.two.padding = Thickness(1);
    assert(bar.two.part!ContentPresenter("presenter").margin == Thickness(1));
}

unittest
{
    // A style is an object like any other: it has a name, is kept, is based on
    // one that is there already, and needs no class where only a style can be.
    auto page = new Page;
    page.load!`Page {
        styles: [
            Style => base { target: Button, padding: 2, borderThickness: 1 },
            Style => derived { target: Button, basedOn: base, padding: 7 }
        ],
        Button => one { style: base }
        Button => two { style: { basedOn: derived, borderThickness: 5 } }
    }`;

    assert(page.derived.basedOn is page.base);
    assert(page.one.padding == Thickness(2) && page.one.borderThickness == Thickness(1));
    assert(page.two.style.target is typeid(Button), "it is for what it is written in");
    assert(page.two.padding == Thickness(7) && page.two.borderThickness == Thickness(5));

    // It says when the one it is based on is not there yet.
    import cherry.core.juice.syntax : JUICEException;
    import std.exception : collectException;

    auto early = collectException!JUICEException((new Page).load!`Page {
        Button { style: { basedOn: derived, padding: 1 } }
    }`);
    assert(early !is null && early.message.length);
}

unittest
{
    // A binding in a style is about the control, whatever the class around it
    // has by the same name; a constant stays a constant.
    auto page = new Page;
    page.width = 500;
    page.load!`Page {
        Button => one {
            width: 30,
            style: Style {
                minHeight: @width,
                maxWidth: @{ width * 2 + small },
                opacity: @{ isEnabled ? 1 : 0.5 },
                State { when: @{ width > 50 }, padding: @{ borderThickness }, borderThickness: 4 }
            }
        }
    }`;

    assert(page.one.minHeight == 30 && page.one.maxWidth == 63 && page.one.opacity == 1);
    page.one.width = 60;
    assert(page.one.minHeight == 60 && page.one.maxWidth == 123);
    assert(page.one.borderThickness == Thickness(4) && page.one.padding == Thickness(4));
    page.one.enabled = false;
    assert(page.one.opacity == 0.5f);
}

unittest
{
    // A path leads out of the control, and whatever changes on the way counts.
    auto page = new Page;
    page.load!`Page {
        Lamp => lamp {
            style: {
                minHeight: @shade.depth,
                State { when: @{ shade.depth > 5 }, padding: 1 }
                State { when: @default, borderThickness: 3 }
            }
        }
    }`;

    auto lamp = page.lamp;
    assert(lamp.minHeight == 0 && lamp.padding == Thickness(0));

    lamp.shade = new Shade;
    lamp.shade.depth = 6;
    assert(lamp.minHeight == 6 && lamp.padding == Thickness(1));

    auto other = new Shade;
    other.depth = 2;
    lamp.shade = other;
    assert(lamp.minHeight == 2 && lamp.padding == Thickness(0));

    // The name of a property may be a word D has taken.
    lamp.default_ = true;
    assert(lamp.borderThickness == Thickness(3));
}

unittest
{
    // A template by itself, with a part in every place there is: among the
    // properties, in one of them, in a list.
    import cherry.ui.controls.grid : Grid;

    auto w = makeWindow();
    auto page = new Page;
    page.load!`Page {
        Lamp => lamp {
            level: 40,
            template: Template => look {
                StackPanel => panel {
                    Border => top { height: @level, background: SolidColorBrush { color: "#ff0000" } }
                    Border => bottom {
                        Grid.row: 1,
                        Grid.column: @{ level / 20 },
                        child: TextBlock => caption { text: @{ level > 50 ? "bright" : "dim" } }
                    }
                    StackPanel => row {
                        children: [ TextBlock { text: "a" }, Border => last { width: @{ top.height / 2 } } ]
                    }
                }
                State { when: @{ level > 50 }, bottom.Grid.row: 0, top.background: SolidColorBrush { color: "#0000ff" } }
            }
        }
        Lamp => other { template: look }
    }`;

    w.window.content = page;
    w.window.updateLayout();

    auto lamp = page.lamp, other = page.other;
    auto panel = lamp.part!StackPanel("panel"), row = lamp.part!StackPanel("row");
    auto top = lamp.part!Border("top"), bottom = lamp.part!Border("bottom");

    assert(lamp.template_ is page.look && other.template_ is page.look);
    assert(panel.children.length == 3 && panel.children[0] is top && panel.children[1] is bottom);
    assert(row.children.length == 2 && row.children[1] is lamp.part("last"));
    assert(top.actualHeight == 40 && other.part!Border("top").actualHeight == 1);
    assert(lamp.part!Border("last").width == 20);
    assert(Grid.getRow(bottom) == 1 && Grid.getColumn(bottom) == 2);
    assert(bottom.child is lamp.part("caption") && lamp.part!TextBlock("caption").text == "dim");

    // The elements are there for each control, and the brush once for all.
    assert(other.part!StackPanel("row") !is row);
    assert(other.part!Border("top").background is top.background);
    assert(top.background.colorOf == Color.fromJuice("#ff0000"));

    lamp.level = 60;
    assert(Grid.getRow(bottom) == 0 && Grid.getColumn(bottom) == 3);
    assert(lamp.part!Border("last").width == 30);
    assert(top.background.colorOf == Color.fromJuice("#0000ff"));
    assert(lamp.part!TextBlock("caption").text == "bright");
    assert(Grid.getRow(other.part!Border("bottom")) == 1);
}

unittest
{
    // A control in a template can have a template of its own.  Names are looked up
    // in the innermost one: there `padding` is the padding of the button, and a
    // part of the outer one is out of reach.
    auto w = makeWindow();
    auto page = new Page;
    page.load!`Page {
        Lamp => lamp {
            padding: 3,
            template: {
                StackPanel => panel {
                    Button => button {
                        padding: @{ padding },
                        style: { opacity: 0.5, State { when: @{ !isEnabled }, opacity: 0.25 } },
                        template: {
                            Border => panel { padding: @padding, Border => inside { width: 10 } }
                            State { when: @isPressed, inside.width: 20 }
                        }
                    }
                }
                State { when: @{ !isEnabled }, button.opacity: 0.75, panel.opacity: 0.5 }
            }
        }
    }`;
    w.window.content = page;
    w.window.updateLayout();

    auto button = page.lamp.part!Button("button");
    auto inner = button.part!Border("panel");

    assert(page.lamp.part("inside") is null && page.lamp.part("panel") !is inner);
    assert(button.padding == Thickness(3) && inner.padding == Thickness(3));
    assert(button.opacity == 0.5f);

    page.lamp.enabled = false;
    assert(page.lamp.part("panel").getValue(Element.opacityProperty).get!float == 0.5f);
    assert(button.opacity == 0.75f, "the template it is in has more to say than its style");
}

unittest
{
    // The colours of a palette, which a style names and does not know.
    auto page = new Page;
    page.load!`Page {
        styles: [
            Style {
                target: Button,
                background: @palette.buttonBackground,
                foreground: @palette.text,
                minHeight: 20,
                template: Template {
                    Border => border { background: @background, borderBrush: @palette.focus }
                }
                State { when: @isMouseOver, background: @palette.buttonBackgroundHot }
            }
        ],
        Button => one { }
        Button => two { palette: { focus: "#00ff00", buttonBackgroundHot: "#ff0000" } }
    }`;

    static Palette plain(string window, string button, string hot)
    {
        auto palette = new Palette;
        palette.window = Brush.fromJuice(window);
        palette.buttonBackground = Brush.fromJuice(button);
        palette.buttonBackgroundHot = Brush.fromJuice(hot);
        return palette;
    }

    // Without one there are no colours, which is what a button without a style has.
    assert(page.one.palette is null && page.one.background is null);
    assert(page.one.valueOrigin(Button.backgroundProperty) == ValueOrigin.default_);

    auto w = makeWindow();
    auto light = plain("#ffffff", "#eeeeee", "#dddddd");
    w.window.palette = light;
    w.window.content = page;
    w.window.updateLayout();

    assert(page.one.palette is light && page.one.background is light.buttonBackground);
    assert(page.one.foreground is null, "a colour nobody has filled in is none");

    // The second one has two colours of its own, and shares the rest.
    assert(page.two.background is light.buttonBackground);
    assert(page.one.part!Border("border").borderBrush is null);
    assert(page.two.part!Border("border").borderBrush.colorOf == Color.fromJuice("#00ff00"));
    assert(page.two.palette.window is light.window);

    // Another palette for all of them: nothing is built anew, and what is their own
    // stays.
    auto border = page.two.part!Border("border");
    auto dark = plain("#000000", "#333333", "#444444");
    w.window.palette = dark;

    assert(page.one.background is dark.buttonBackground && page.two.background is dark.buttonBackground);
    assert(page.two.part!Border("border") is border);
    assert(border.background is dark.buttonBackground);
    assert(border.borderBrush.colorOf == Color.fromJuice("#00ff00"));

    w.platform.host.onMouseMove(5, 5);
    assert(page.one.background is dark.buttonBackgroundHot);
    w.platform.host.onMouseMove(5, 25);
    assert(page.one.background is dark.buttonBackground);
    assert(page.two.background.colorOf == Color.fromJuice("#ff0000"));

    // Out of the window it has what it had before.
    page.detach();
    assert(page.one.palette is null && page.one.background is null);
    assert(page.two.palette !is null && page.two.palette.window is null);
}

unittest
{
    import std.exception : assertThrown;

    // What a style or a template gives is one for all the controls, and cannot be
    // changed for them later on.
    static SolidColorBrush white()
    {
        return new SolidColorBrush(Color.white);
    }

    auto plain = white(), hot = white(), inside = white(), ink = white();

    auto style = new StyleFor!Button;
    style.background = plain;
    style.when(b => b.isMouseOver).background = hot;
    style.focusPen = new Pen(ink, 2);

    auto look = new TemplateFor!Button;
    look.add!Border.background = inside;

    assert(plain.isFrozen && hot.isFrozen && inside.isFrozen && ink.isFrozen);

    // What a control is given itself remains its own.
    auto button = new Button;
    auto own = white();
    button.background = own;
    own.color = Color.black;
    assert(!own.isFrozen);

    // One that follows something cannot be for all, and is not taken.
    auto bound = new SolidColorBrush;
    bindProperty(bound, SolidColorBrush.colorProperty, own, SolidColorBrush.colorProperty);
    assertThrown(style.background = bound);

    button = new Button;
    button.style = style;
    assert(button.background is plain);
    own.color = Color.white;
    assert(bound.color == Color.white);
}

unittest
{
    // What stops the build, each beside the nearest thing that does not.
    enum builds(string markup) = __traits(compiles, (new Page).load!(markup));
    enum style(string text) = builds!("Page { Button => one { style: { " ~ text ~ " } } }");
    enum look(string text) = builds!("Page { Button => one { template: { " ~ text ~ " } } }");

    // Who it is for.
    static assert( builds!`Page { styles: [ Style { target: Button, padding: 1 } ] }`);
    static assert(!builds!`Page { styles: [ Style { padding: 1 } ] }`);
    static assert(!builds!`Page { styles: [ Style { target: Buton, padding: 1 } ] }`);
    static assert(!builds!`Page { styles: [ Style { target: small, padding: 1 } ] }`);
    static assert( builds!`Page { Button { style: Style { target: Control, padding: 1 } } }`);
    static assert(!builds!`Page { Button { style: Style { target: Border, padding: 1 } } }`);

    // What goes into a palette stays as it is, and so nothing in there follows anything.
    // A brush on an element does, also on one inside of an element with a palette.
    static assert( builds!`Page { Border { palette: { accent: SolidColorBrush { color: "#ffffff" } } } }`);
    static assert( builds!`Page { Border { background: SolidColorBrush { color: @paints.tint } } }`);
    static assert(!builds!`Page { Border { palette: { accent: SolidColorBrush { color: @paints.tint } } } }`);
    static assert(!builds!`Page { Border { palette: { accent: @paints.brush } } }`);
    static assert( builds!`Page { Border { palette: { text: "#ffffff" }, background: SolidColorBrush { color: @paints.tint } } }`);
    static assert( builds!`Page { Border { palette: { text: "#ffffff" }, Border { background: SolidColorBrush { color: @paints.tint } } } }`);

    // The names and the types of properties, of values and of what is bound.
    static assert( style!`padding: "1,2"`);
    static assert(!style!`pading: 1`);
    static assert(!style!`padding: "one"`);
    static assert(!style!`isPressed: true`, "nobody sets it");
    static assert( style!`minHeight: @width`);
    static assert(!style!`minHeight: @widht`);
    static assert(!style!`minHeight: @padding`);
    static assert(!style!`minHeight: @@width`, "one way only");
    static assert( style!`minHeight: small`);
    static assert(!style!`minHeight: @small`, "a constant does not change");
    static assert(!style!`content: Border { }`, "there would be one for all the buttons");
    static assert( style!`borderBrush: SolidColorBrush { color: "#ffffff" }`);
    static assert(!style!`borderBrush: SolidColorBrush { color: @padding }`);
    static assert( style!`background: @palette.accent`);
    static assert(!style!`background: @palette.acent`);
    static assert(!style!`padding: @palette.accent`);
    static assert(!style!`Border { }`);

    // States.
    static assert( style!`State { when: @isPressed, padding: 1 }`);
    static assert(!style!`State { padding: 1 }`);
    static assert(!style!`State { when: true, padding: 1 }`);
    static assert(!style!`State { when: @padding, padding: 1 }`);
    static assert(!style!`State { when: @isPressed, when: @isDefault, padding: 1 }`);
    static assert(!style!`State => pressed { when: @isPressed, padding: 1 }`);
    static assert(!style!`State { when: @isPressed, State { when: @isDefault, padding: 1 } }`);
    static assert(!builds!`Page { Button { State { when: @isPressed, padding: 1 } } }`);

    // What a template consists of.
    static assert( look!`Border { Border { } }`);
    static assert(!look!`Border { } Border { }`);
    static assert(!look!`padding: 1, Border { }`);
    static assert(!look!`SolidColorBrush { }`);
    static assert(!look!`Border { Border { } Border { } }`);
    static assert(!look!`TextBlock { Border { } }`);
    static assert(!look!`Border { child: Border { }, Border { } }`);
    static assert(!look!`Border { width: Border { } }`);
    static assert(!look!`StackPanel { children: [ "text" ] }`);

    // Parts and their names.
    static assert( look!`Border => a { Border => b { width: @a.height } }`);
    static assert(!look!`Border => a { Border => a { } }`);
    static assert(!look!`Border => a { Border => b { width: @a.heigth } }`);
    static assert(!look!`Border => a { Border => b { width: @a } }`);
    static assert(!look!`Border => a { Border => b { child: a } }`);
    static assert(!look!`Border => a { Border => b { a.width: 1 } }`);
    static assert(!look!`Border { background: SolidColorBrush => fill { } }`);
    static assert(!look!`Border { background: SolidColorBrush { color: @opacity } }`);
    static assert( look!`Border => a { } State { when: @isPressed, a.width: 1 }`);
    static assert(!look!`Border => a { } State { when: @isPressed, b.width: 1 }`);
    static assert(!look!`Border => a { } State { when: @isPressed, width: 1 }`);
    static assert(!look!`Border => a { } State { when: @isPressed, a.widht: 1 }`);
}
