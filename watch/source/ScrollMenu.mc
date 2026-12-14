import Toybox.Graphics;
import Toybox.Lang;
import Toybox.System;
import Toybox.Timer;
import Toybox.WatchUi;

// Menus whose highlighted row scrolls long sermon titles sideways
// (a marquee), since the standard menus cut them off.

// Sizes follow each watch's fonts and screen (218 to 486 pixels wide), so
// the same menus fit every supported music watch.
module Layout {
    // Scale a length designed for the 454-pixel FR970 screen.
    function px(n as Number) as Number {
        var v = n * System.getDeviceSettings().screenWidth / 454;
        return v < 1 ? 1 : v;
    }

    function isRound() as Boolean {
        return System.getDeviceSettings().screenShape == System.SCREEN_SHAPE_ROUND;
    }

    // Left/right text margin: round screens need more room at the edges.
    function margin() as Number {
        return isRound() ? px(36) : px(12);
    }
}

function newScrollMenu(title as String) as WatchUi.CustomMenu {
    var sub = Graphics.getFontHeight(Graphics.FONT_XTINY);
    var pad = Layout.px(16);
    return new WatchUi.CustomMenu(Graphics.getFontHeight(Graphics.FONT_TINY) + sub + pad, Graphics.COLOR_BLACK, {
        :title => new MenuTitle(title),
        :focusItemHeight => Graphics.getFontHeight(Graphics.FONT_SMALL) + sub + pad * 2
    });
}

class MenuTitle extends WatchUi.Drawable {
    private var _text as String;

    function initialize(text as String) {
        Drawable.initialize({});
        _text = text;
    }

    function draw(dc as Graphics.Dc) as Void {
        dc.setColor(Graphics.COLOR_WHITE, Graphics.COLOR_TRANSPARENT);
        dc.drawText(dc.getWidth() / 2, dc.getHeight() / 2, Graphics.FONT_SMALL, _text,
            Graphics.TEXT_JUSTIFY_CENTER | Graphics.TEXT_JUSTIFY_VCENTER);
    }
}

// One row: a label (scrolls when highlighted and too long), an optional
// sub-label, and an optional tick box.
class ScrollItem extends WatchUi.CustomMenuItem {
    private var _label as String;
    private var _sub as String?;
    private var _hasBox as Boolean;
    private var _on as Boolean;

    function initialize(id as Object, label as String, sub as String?, hasBox as Boolean, on as Boolean) {
        CustomMenuItem.initialize(id, {});
        _label = label;
        _sub = sub;
        _hasBox = hasBox;
        _on = on;
    }

    function isOn() as Boolean { return _on; }
    function setOn(on as Boolean) as Void { _on = on; WatchUi.requestUpdate(); }
    function toggle() as Boolean { setOn(!_on); return _on; }
    function setSub(sub as String?) as Void { _sub = sub; WatchUi.requestUpdate(); }

    function draw(dc as Graphics.Dc) as Void {
        var w = dc.getWidth();
        var h = dc.getHeight();
        var focused = isFocused();
        var left = Layout.margin();
        var right = Layout.margin();

        if (_hasBox) {
            var size = Layout.px(26);
            var by = (h - size) / 2;
            var r = Layout.px(5);
            dc.setPenWidth(Layout.px(3));
            dc.setColor(_on ? 0xC8A04A : Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
            if (_on) {
                dc.fillRoundedRectangle(left, by, size, size, r);
                dc.setColor(Graphics.COLOR_BLACK, Graphics.COLOR_TRANSPARENT);
                // Tick mark, as fractions of the box so it scales.
                dc.drawLine(left + size * 6 / 26, by + size / 2, left + size * 11 / 26, by + size * 19 / 26);
                dc.drawLine(left + size * 11 / 26, by + size * 19 / 26, left + size * 20 / 26, by + size * 7 / 26);
            } else {
                dc.drawRoundedRectangle(left, by, size, size, r);
            }
            dc.setPenWidth(1);
            left += size + Layout.px(14);
        }

        var avail = w - left - right;
        var font = focused ? Graphics.FONT_SMALL : Graphics.FONT_TINY;
        var subFont = Graphics.FONT_XTINY;
        var fh = dc.getFontHeight(font);
        var sh = _sub == null ? 0 : dc.getFontHeight(subFont);
        var top = (h - fh - sh) / 2;

        dc.setColor(focused ? Graphics.COLOR_WHITE : Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
        var tw = dc.getTextWidthInPixels(_label, font);
        dc.setClip(left, top, avail, fh);
        if (focused && tw > avail) {
            var gap = Layout.px(60);
            var off = Marquee.offset(self, tw + gap);
            dc.drawText(left - off, top, font, _label, Graphics.TEXT_JUSTIFY_LEFT);
            dc.drawText(left - off + tw + gap, top, font, _label, Graphics.TEXT_JUSTIFY_LEFT);
            Marquee.scheduleRedraw();
        } else {
            dc.drawText(left, top, font, _label, Graphics.TEXT_JUSTIFY_LEFT);
        }
        dc.clearClip();

        if (_sub != null) {
            dc.setColor(Graphics.COLOR_LT_GRAY, Graphics.COLOR_TRANSPARENT);
            dc.setClip(left, top + fh, avail, sh);
            dc.drawText(left, top + fh, subFont, _sub as String, Graphics.TEXT_JUSTIFY_LEFT);
            dc.clearClip();
        }
    }
}

// Shared clock for the scrolling row: pause, scroll one full length,
// pause again. Redraws are only scheduled while a long row is on screen.
module Marquee {
    const PAUSE_MS = 1200;
    const PX_PER_SEC = 70;  // on a 454-pixel screen; scaled per watch

    var _item as Object? = null;
    var _start as Number = 0;
    var _timer as Timer.Timer? = null;
    var _pending as Boolean = false;

    function offset(item as Object, cycle as Number) as Number {
        var now = System.getTimer();
        if (_item != item) {
            _item = item;
            _start = now;
        }
        var speed = Layout.px(PX_PER_SEC);
        var cycleMs = PAUSE_MS + cycle * 1000 / speed;
        var t = (now - _start) % cycleMs;
        return t < PAUSE_MS ? 0 : (t - PAUSE_MS) * speed / 1000;
    }

    function scheduleRedraw() as Void {
        if (_pending) {
            return;
        }
        if (_timer == null) {
            _timer = new Timer.Timer();
        }
        _pending = true;
        (_timer as Timer.Timer).start(new Lang.Method(Marquee, :onTick), 80, false);
    }

    function onTick() as Void {
        _pending = false;
        WatchUi.requestUpdate();
    }
}
