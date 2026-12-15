import Toybox.Lang;
import Toybox.Media;

// Feeds the watch's music player. It starts at the chosen sermon and
// resumes from where it was last paused. Next and previous move through
// the other sermons on the watch.
class SermonContentDelegate extends Media.ContentDelegate {

    function initialize() {
        ContentDelegate.initialize();
    }

    function getContentIterator() as Media.ContentIterator? {
        return new SermonIterator();
    }

    function resetContentIterator() as Media.ContentIterator? {
        return getContentIterator();
    }

    // The player reports every pause, stop and skip with the current
    // position (seconds). Save it so the next play resumes there.
    function onSong(refId as Object, songEvent as Media.SongEvent, position as Number or Media.PlaybackPosition) as Void {
        if (songEvent == Media.SONG_EVENT_COMPLETE) {
            Library.savePosition(refId, 0, true);
            return;
        }
        if (songEvent == Media.SONG_EVENT_START || songEvent == Media.SONG_EVENT_RESUME) {
            return;
        }
        if (position instanceof Number && position > 0) {
            Library.savePosition(refId, position, false);
        }
    }
}

class SermonIterator extends Media.ContentIterator {

    private var _codes as Array<String>;
    private var _i as Number = 0;
    private var _album as String;  // loaded once, not on every track lookup

    function initialize() {
        ContentIterator.initialize();
        _album = Library.appName();
        Library.reconcile();
        _codes = Library.libCodes();
        var cur = Library.currentCode();
        if (cur != null) {
            var i = _codes.indexOf(cur);
            _i = i < 0 ? 0 : i;
        }
    }

    private function contentAt(i as Number, active as Boolean) as Media.Content? {
        if (i < 0 || i >= _codes.size()) {
            return null;
        }
        var s = Library.getSermon(_codes[i]);
        var ref = Library.refFor(s);
        if (ref == null) {
            return null;
        }
        s = s as Dictionary;
        var obj = Library.cachedObj(ref);
        if (obj == null) {
            return null;  // file was removed from the watch's media storage
        }
        var md = obj.getMetadata();
        md.title = Library.str(s["t"]);
        md.artist = _codes[i] + " · " + Library.str(s["p"]);
        md.album = _album;
        if (!active) {
            return new Media.Content(ref, md);
        }
        var start = (s["done"] == true) ? 0 : Library.num(s["pos"], 0);
        return new Media.ActiveContent(ref, md, start);
    }

    function get() as Media.Content? {
        return contentAt(_i, true);
    }

    function next() as Media.Content? {
        if (_i + 1 >= _codes.size()) {
            return null;
        }
        _i++;
        Library.setStart(_codes[_i], false);
        return get();
    }

    function previous() as Media.Content? {
        if (_i <= 0) {
            return null;
        }
        _i--;
        Library.setStart(_codes[_i], false);
        return get();
    }

    function peekNext() as Media.Content? {
        return contentAt(_i + 1, false);
    }

    function peekPrevious() as Media.Content? {
        return contentAt(_i - 1, false);
    }

    function canSkip() as Boolean {
        return true;
    }

    function shuffling() as Boolean {
        return false;
    }

    function getPlaybackProfile() as Media.PlaybackProfile? {
        var p = new Media.PlaybackProfile();
        p.playbackControls = [
            Media.PLAYBACK_CONTROL_SKIP_BACKWARD,
            Media.PLAYBACK_CONTROL_SKIP_FORWARD,
            Media.PLAYBACK_CONTROL_PREVIOUS,
            Media.PLAYBACK_CONTROL_NEXT,
            Media.PLAYBACK_CONTROL_LIBRARY,
            Media.PLAYBACK_CONTROL_SOURCE
        ];
        // Custom skip lengths need Connect IQ 4.2.4; older watches use their defaults.
        if (p has :skipBackwardTimeDelta) {
            p.skipBackwardTimeDelta = 15;
            p.skipForwardTimeDelta = 30;
        }
        p.attemptSkipAfterThumbsDown = false;
        p.requirePlaybackNotification = false;
        p.skipPreviousThreshold = 5;
        p.playSpeedMultipliers = [
            Media.PLAYBACK_SPEED_NORMAL,
            Media.PLAYBACK_SPEED_FAST,
            Media.PLAYBACK_SPEED_FASTEST
        ];
        return p;
    }
}
