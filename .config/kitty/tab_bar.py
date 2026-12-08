"""Full-width kitty tabs.

Every tab claims the whole bar during kitty's layout pass, which makes kitty
split the bar evenly between all tabs. The real pass then pads the title out
to the width it was given, so the bar has no gaps.
"""

from kitty.tab_bar import draw_title


def draw_tab(draw_data, screen, tab, before, max_tab_length, index, is_last, extra_data):
    width = max(1, max_tab_length)
    if is_last and not extra_data.for_layout:
        width = max(width, screen.columns - before)

    screen.draw(' ')
    draw_title(draw_data, screen, tab, index, 0)

    over = screen.cursor.x - before - (width - 1)
    if over > 0:
        screen.cursor.x -= over + 1
        screen.draw('…')

    used = screen.cursor.x - before
    if used < width:
        screen.draw(' ' * (width - used))
    return screen.cursor.x
