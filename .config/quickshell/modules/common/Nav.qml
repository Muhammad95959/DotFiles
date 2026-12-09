pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick

// Shared index math for every modal list and grid. Nothing here holds state:
// each menu keeps its own selectedIndex and passes its own count, so the same
// helpers serve a filtered search list, a grid, or a nested pane.
//
// Arrows never wrap: they stop at the edge of the list, column or row. Only
// Tab/Backtab wrap, through `wrap`.
QtObject {
    function wrap(n, i, d) {
        if (n <= 0)
            return 0;
        return ((i + d) % n + n) % n;
    }

    function clamp(n, i, d) {
        if (n <= 0)
            return 0;
        return Math.max(0, Math.min(i + d, n - 1));
    }

    // Left/right: stays inside the current row, including a partial last row.
    function row(n, i, cols, d) {
        if (n <= 0 || cols <= 0)
            return i;
        const start = Math.floor(i / cols) * cols;
        const end = Math.min(start + cols, n) - 1;
        const next = i + d;
        return (next < start || next > end) ? i : next;
    }

    // Up/down: keeps the column and stops at the first/last row.
    function column(n, i, cols, d) {
        if (n <= 0 || cols <= 0)
            return i;
        const rows = Math.ceil(n / cols);
        const nextRow = Math.floor(i / cols) + d;
        if (nextRow < 0 || nextRow >= rows)
            return i;
        const next = nextRow * cols + (i % cols);
        return next < n ? next : i;
    }

    // PageUp/PageDown: moves whole rows, keeps the column, clamps at the ends.
    // `rows` is how many rows the caller can show at once.
    function page(n, i, cols, rows, d) {
        if (n <= 0)
            return i;
        const step = Math.max(1, Math.floor(rows));
        if (cols <= 1)
            return clamp(n, i, d * step);
        const total = Math.ceil(n / cols);
        let r = Math.max(0, Math.min(Math.floor(i / cols) + d * step, total - 1));
        let next = r * cols + (i % cols);
        while (next >= n && r > 0) {
            r--;
            next = r * cols + (i % cols);
        }
        return next >= n ? n - 1 : next;
    }

    function first(n) {
        return 0;
    }
    function last(n) {
        return n > 0 ? n - 1 : 0;
    }
    function at(n, i) {
        return n <= 0 ? 0 : Math.max(0, Math.min(i, n - 1));
    }

    // Case-insensitive, whitespace-tokenized search used by the pickers.
    function matches(query, hay) {
        const q = String(query === undefined || query === null ? "" : query).toLowerCase().trim();
        if (q === "")
            return true;
        const h = String(hay === undefined || hay === null ? "" : hay).toLowerCase();
        const toks = q.split(/\s+/);
        for (let i = 0; i < toks.length; i++)
            if (!h.includes(toks[i]))
                return false;
        return true;
    }

    // Maps a navigation key to the next index, or -1 when the key is not a
    // navigation key. `cols` 1 means a plain vertical list. Tab/Backtab wrap;
    // arrows clamp exactly like the pickers do. Left/Right/Home/End stay with a
    // focused text field in a plain list and only drive 2D grids.
    function keyIndex(event, n, i, cols, rows) {
        if (!event || n <= 0)
            return -1;
        const c = Math.max(1, Math.floor(cols || 1));
        const r = Math.max(1, Math.floor(rows || 1));
        switch (event.key) {
        case Qt.Key_Tab:
            return wrap(n, i, (event.modifiers & Qt.ShiftModifier) ? -1 : 1);
        case Qt.Key_Backtab:
            return wrap(n, i, -1);
        case Qt.Key_Left:
            return c > 1 ? row(n, i, c, -1) : -1;
        case Qt.Key_Right:
            return c > 1 ? row(n, i, c, 1) : -1;
        case Qt.Key_Up:
            return c > 1 ? column(n, i, c, -1) : clamp(n, i, -1);
        case Qt.Key_Down:
            return c > 1 ? column(n, i, c, 1) : clamp(n, i, 1);
        case Qt.Key_Home:
            return c > 1 ? first(n) : -1;
        case Qt.Key_End:
            return c > 1 ? last(n) : -1;
        case Qt.Key_PageUp:
            return page(n, i, c, r, -1);
        case Qt.Key_PageDown:
            return page(n, i, c, r, 1);
        default:
            return -1;
        }
    }

    // First item on the page that holds `i`. `cols` 1 is a plain list.
    function pageStart(i, cols, rows) {
        const size = Math.max(1, Math.floor(cols)) * Math.max(1, Math.floor(rows));
        return Math.floor(Math.max(0, i) / size) * size;
    }

    // The only helpers that touch a view. Still stateless: they move the scroll
    // position of the ListView/GridView handed to them. A menu whose LazyLoader
    // has not built its list yet passes nothing and nothing happens.
    // ListView.Beginning and GridView.Beginning are the same PositionMode value,
    // so one constant serves both.
    function snap(view, i, cols, rows) {
        if (!view || i < 0)
            return;
        try {
            view.positionViewAtIndex(pageStart(i, cols, rows), ListView.Beginning);
        } catch (e) {}
    }

    // Minimal reveal: scroll only as far as needed to show `i`, which is what
    // short lists want so they do not jump a whole page while arrowing.
    function follow(view, i) {
        if (!view || i < 0)
            return;
        try {
            view.positionViewAtIndex(i, ListView.Contain);
        } catch (e) {}
    }
}
