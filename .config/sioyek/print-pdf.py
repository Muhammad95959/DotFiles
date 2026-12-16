#!/usr/bin/env python3
# Usage: print-pdf.py <pdf_path> [zero_based_page]
# Opens the GTK print dialog for the given PDF, starting on the current page.
import os
import sys

import gi

gi.require_version("Gtk", "3.0")
gi.require_version("Poppler", "0.18")

from gi.repository import GLib, Gtk, Poppler


def main() -> int:
    if len(sys.argv) < 2:
        print(f"usage: {sys.argv[0]} <pdf_path> [page]", file=sys.stderr)
        return 2

    pdf_path = os.path.abspath(sys.argv[1])
    try:
        start_page = int(sys.argv[2]) if len(sys.argv) > 2 else 0
    except ValueError:
        start_page = 0

    document = Poppler.Document.new_from_file(GLib.filename_to_uri(pdf_path, None), None)
    n_pages = document.get_n_pages()
    if n_pages == 0:
        print("PDF has no pages", file=sys.stderr)
        return 1
    start_page = max(0, min(start_page, n_pages - 1))

    def draw_page(_operation, context, page_num):
        page = document.get_page(page_num)
        page_w, page_h = page.get_size()
        width = context.get_width()
        height = context.get_height()
        scale = min(width / page_w, height / page_h)

        cr = context.get_cairo_context()
        cr.save()
        cr.translate((width - page_w * scale) / 2, (height - page_h * scale) / 2)
        cr.scale(scale, scale)
        page.render_for_printing(cr)
        cr.restore()

    operation = Gtk.PrintOperation()
    operation.set_job_name(os.path.basename(pdf_path))
    operation.set_n_pages(n_pages)
    operation.set_current_page(start_page)
    operation.set_embed_page_setup(True)
    operation.connect("draw-page", draw_page)

    result = operation.run(Gtk.PrintOperationAction.PRINT_DIALOG, None)
    if result == Gtk.PrintOperationResult.ERROR:
        print(operation.get_error(), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
