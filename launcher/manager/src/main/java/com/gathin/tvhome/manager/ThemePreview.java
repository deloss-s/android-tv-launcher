package com.gathin.tvhome.manager;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.RectF;
import android.view.View;

/** A small drawing of Home in a theme: its wallpaper, the clock, the pills and two rows of tiles. */
final class ThemePreview extends View {
    private final Bitmap wallpaper;
    private final Palette palette;
    private final int columns;
    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
    private final RectF r = new RectF();

    ThemePreview(Context context, Bitmap wallpaper, Palette palette, int columns) {
        super(context);
        this.wallpaper = wallpaper;
        this.palette = palette;
        this.columns = columns;
    }

    @Override
    protected void onDraw(Canvas c) {
        float u = getWidth() / 960f;   // the launcher's own layout is 960dp wide
        r.set(0, 0, getWidth(), getHeight());
        c.drawBitmap(wallpaper, null, r, paint);
        bar(c, 62 * u, 30 * u, 110 * u, 8 * u, palette.tertiary);
        bar(c, 62 * u, 56 * u, 104 * u, 36 * u, palette.onSurface);
        for (int i = 0; i < 3; i++) bar(c, (470 + i * 145) * u, 59 * u, 133 * u, 42 * u, palette.containerHigh);
        bar(c, 70 * u, 172 * u, 230 * u, 34 * u, palette.onSurface);
        float cell = 828 * u / columns, w = cell - 26 * u, h = w * 101 / 180;
        for (int i = 0; i < columns + 2; i++) {
            float x = 79 * u + i % columns * cell, y = 258 * u + i / columns * (h + 26 * u);
            r.set(x, y, x + w, y + h);
            paint.setColor(i == 0 ? palette.onSurface : Palette.alpha(palette.onSurfaceVariant, 0x8C));
            c.drawRoundRect(r, 20 * u, 20 * u, paint);
            if (i > 0) continue;
            r.inset(-8 * u, -8 * u);
            paint.setStyle(Paint.Style.STROKE);
            paint.setStrokeWidth(5 * u);
            paint.setColor(palette.primary);
            c.drawRoundRect(r, 28 * u, 28 * u, paint);
            paint.setStyle(Paint.Style.FILL);
        }
        bar(c, 368 * u, 461 * u, 244 * u, 42 * u, palette.containerHigh);
    }

    private void bar(Canvas c, float x, float y, float w, float h, int color) {
        r.set(x, y, x + w, y + h);
        paint.setColor(color);
        c.drawRoundRect(r, h / 2, h / 2, paint);
    }
}
