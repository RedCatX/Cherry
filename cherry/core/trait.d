module cherry.core.trait;

template GetEventHandlerType(alias func)
{
    import std.traits : ReturnType, Parameters;
    import cherry.core.multicast : EventAccessor;

    alias RT = ReturnType!func;

    static assert(Parameters!func.length == 0,
                  "GetEventHandlerType: `" ~ func.stringof ~ "` must take no parameters");

    static if (is(RT == EventAccessor!Handler, Handler))
    {
        static assert(is(Handler == delegate),
                      "GetEventHandlerType: EventHandler type `" ~ Handler.stringof ~
                      "` must be a delegate");

        static if (is(Handler == delegate))
            alias GetEventHandlerType = Handler;
    }
    else
    {
        static assert(false,
                      "GetEventHandlerType: `" ~ func.stringof ~
                      "` must return EventAccessor!H, but returns `" ~ RT.stringof ~ "`");
    }
}