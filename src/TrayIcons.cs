// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 SVTagan
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
namespace HdmiArcSurround
{
    public static class TrayIcons
    {
        [DllImport("user32.dll")] private static extern bool DestroyIcon(IntPtr handle);
        public static Icon Create(string state)
        {
            Color dot=state=="Running"?Color.FromArgb(63,195,112):
                state=="Starting"?Color.FromArgb(255,185,48):Color.FromArgb(150,150,150);
            using(var bmp=new Bitmap(32,32))
            using(var g=Graphics.FromImage(bmp))
            using(var outline=new Pen(Color.FromArgb(32,37,43),3))
            using(var fill=new SolidBrush(Color.White))
            using(var badge=new SolidBrush(dot))
            {
                g.SmoothingMode=SmoothingMode.AntiAlias;
                g.Clear(Color.Transparent);
                Point[] speaker={new Point(3,12),new Point(9,12),new Point(16,6),new Point(16,26),new Point(9,20),new Point(3,20)};
                g.DrawPolygon(outline,speaker);
                g.FillPolygon(fill,speaker);
                using(var wave=new Pen(Color.White,2.4f)) {
                    wave.StartCap=LineCap.Round; wave.EndCap=LineCap.Round;
                    g.DrawArc(outline,11,8,14,16,-53,106);
                    g.DrawArc(wave,11,8,14,16,-53,106);
                }
                g.FillEllipse(Brushes.Black,19,19,12,12);
                g.FillEllipse(badge,21,21,8,8);
                IntPtr h=bmp.GetHicon();
                try { using(var icon=Icon.FromHandle(h)) return (Icon)icon.Clone(); }
                finally { DestroyIcon(h); }
            }
        }
    }
}
