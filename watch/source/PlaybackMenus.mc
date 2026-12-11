import Toybox.Lang;
import Toybox.Media;
import Toybox.WatchUi;

// "My sermons": what's on the watch, with where you stopped. Pick one to
// resume, restart or delete it.

function buildMySermonsMenu() as WatchUi.CustomMenu {
    Library.reconcile();
    var m = newScrollMenu("The Table");
    var lib = Library.libCodes();
    for (var i = 0; i < lib.size(); i++) {
        var s = Library.getSermon(lib[i]);
        if (s != null) {
            m.addItem(new ScrollItem(lib[i], lib[i] + " " + s["t"], Library.status(s), false, false));
        }
    }
    m.addItem(new ScrollItem(:get, "Get sermons…", lib.size() == 0 ? "None on watch yet" : null, false, false));
    return m;
}

class MySermonsDelegate extends WatchUi.Menu2InputDelegate {
    private var _menu as WatchUi.Menu2;

    function initialize(menu as WatchUi.Menu2) {
        Menu2InputDelegate.initialize();
        _menu = menu;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :get) {
            var m = buildGetSermonsMenu();
            WatchUi.pushView(m, new GetSermonsDelegate(m), WatchUi.SLIDE_LEFT);
            return;
        }
        var code = id as String;
        var s = Library.getSermon(code);
        if (s == null) { return; }
        var actions = new WatchUi.Menu2({:title => code});
        var pos = s["pos"] as Number;
        if (pos > 0 && s["done"] != true) {
            actions.addItem(new WatchUi.MenuItem("Resume", "from " + Library.fmtTime(pos), :resume, null));
            actions.addItem(new WatchUi.MenuItem("Play from start", null, :restart, null));
        } else {
            actions.addItem(new WatchUi.MenuItem("Play", s["t"] as String, :restart, null));
        }
        actions.addItem(new WatchUi.MenuItem("Delete from watch", null, :delete, null));
        WatchUi.pushView(actions, new SermonActionDelegate(code, _menu), WatchUi.SLIDE_LEFT);
    }
}

class SermonActionDelegate extends WatchUi.Menu2InputDelegate {
    private var _code as String;
    private var _list as WatchUi.Menu2;

    function initialize(code as String, list as WatchUi.Menu2) {
        Menu2InputDelegate.initialize();
        _code = code;
        _list = list;
    }

    function onSelect(item as WatchUi.MenuItem) as Void {
        var id = item.getId();
        if (id == :resume || id == :restart) {
            Library.setStart(_code, id == :restart);
            Media.startPlayback(null);
        } else if (id == :delete) {
            WatchUi.pushView(new WatchUi.Confirmation("Delete " + _code + "?"),
                new DeleteConfirmDelegate(_code, _list), WatchUi.SLIDE_IMMEDIATE);
        }
    }
}

class DeleteConfirmDelegate extends WatchUi.ConfirmationDelegate {
    private var _code as String;
    private var _list as WatchUi.Menu2;

    function initialize(code as String, list as WatchUi.Menu2) {
        ConfirmationDelegate.initialize();
        _code = code;
        _list = list;
    }

    function onResponse(response as WatchUi.Confirm) as Boolean {
        if (response == WatchUi.CONFIRM_YES) {
            Library.deleteSermon(_code);
            var i = _list.findItemById(_code);
            if (i >= 0) {
                _list.deleteItem(i);
            }
            // Leave the actions menu too; the Confirmation closes itself.
            WatchUi.popView(WatchUi.SLIDE_IMMEDIATE);
        }
        return true;
    }
}
