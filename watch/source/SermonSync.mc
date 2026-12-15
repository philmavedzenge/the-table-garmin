import Toybox.Communications;
import Toybox.Lang;
import Toybox.Media;
import Toybox.PersistedContent;

// Runs while the watch is in sync mode (Wi-Fi on). Downloads every queued
// sermon, one at a time, straight into the watch's encrypted media storage.
class SermonSync extends Communications.SyncDelegate {

    private var _todo as Array<String> = [] as Array<String>;
    private var _index as Number = 0;
    private var _failed as Number = 0;
    private var _current as Dictionary? = null;
    private var _stopped as Boolean = false;
    private var _lastError as Number? = null;

    function initialize() {
        SyncDelegate.initialize();
    }

    function isSyncNeeded() as Boolean {
        return Library.queueCodes().size() > 0;
    }

    function onStartSync() as Void {
        _todo = Library.queueCodes();
        _index = 0;
        _failed = 0;
        _lastError = null;
        _stopped = false;
        downloadNext();
    }

    function onStopSync() as Void {
        _stopped = true;
        Communications.cancelAllRequests();
        Communications.notifySyncComplete(null);
    }

    private function downloadNext() as Void {
        if (_stopped) {
            return;
        }
        while (_index < _todo.size()) {
            _current = Library.getQueued(_todo[_index]);
            if (_current != null && Library.isValidHash(_current["h"])) {
                break;
            }
            // Bad audio id from the catalog, or its saved details are
            // missing: it can never download, so drop it from the queue
            // instead of failing every sync.
            Library.dequeue(_todo[_index]);
            if (_current != null) {
                _failed++;
            }
            _index++;
        }
        if (_index >= _todo.size()) {
            Communications.notifySyncComplete(_failed == 0 ? null
                : _failed + " failed" + (_lastError == null ? "" : " (error " + _lastError + ")"));
            return;
        }
        var opts = {
            :method => Communications.HTTP_REQUEST_METHOD_GET,
            :responseType => Communications.HTTP_RESPONSE_CONTENT_TYPE_AUDIO,
            :mediaEncoding => Media.ENCODING_M4A,
            :fileDownloadProgressCallback => method(:onProgress)
        };
        // The SDK's callback type leaves out ContentRef (what audio downloads
        // actually return), so cast the callback to the declared type.
        var cb = method(:onAudio) as Method(responseCode as Number, data as Null or ByteArray or Dictionary or String or PersistedContent.Iterator) as Void;
        Communications.makeWebRequest(Library.audioUrl((_current as Dictionary)["h"] as String), null, opts, cb);
    }

    function onProgress(bytes as Number, total as Number?) as Void {
        if (_stopped) {
            return;
        }
        var part = (total == null || total == 0) ? 0.0 : bytes.toFloat() / total;
        var pct = ((_index + part) * 100 / _todo.size()).toNumber();
        Communications.notifySyncProgress(pct > 99 ? 99 : pct);
    }

    function onAudio(code, data) {
        var ok = (code == 200 || code == 206) && data instanceof Media.ContentRef;
        if (!ok && data instanceof Media.ContentRef) {
            // Stored, but from an error response: it won't play, so remove it.
            try {
                Media.deleteCachedItem(data as Media.ContentRef);
            } catch (e) {
            }
        }
        if (ok) {
            // Record it even if the sync was stopped meanwhile: the file is
            // already in media storage and must stay findable and deletable.
            Library.addDownloaded(_current as Dictionary, (data as Media.ContentRef).getId());
        }
        if (_stopped) {
            return;
        }
        if (!ok) {
            _failed++;
            _lastError = code;
        }
        _index++;
        Communications.notifySyncProgress(_index * 100 / _todo.size());
        downloadNext();
    }
}
