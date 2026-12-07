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
        [DllImport("user32.dll")] private static extern int GetSystemMetrics(int index);
        public static int Size { get { return Math.Max(16,Math.Min(64,GetSystemMetrics(49))); } }
        public const int FrameCount=6;

        // Five rounded bars, occupying nearly the entire small icon.
        public static Icon Create(string state, int size, int frame, bool dark)
        {
            if(size<16 || size>64) throw new ArgumentOutOfRangeException("size");
            Color color=state=="Running" ? (dark?Color.FromArgb(70,200,120):Color.FromArgb(16,128,64)):
                state=="Starting" || state=="Unverified" ? (dark?Color.FromArgb(229,176,71):Color.FromArgb(155,99,10)):
                (dark?Color.FromArgb(180,180,180):Color.FromArgb(92,92,92));
            using(var bmp=new Bitmap(size,size))
            using(var g=Graphics.FromImage(bmp))
            using(var pen=new Pen(color,Math.Max(1.7f,size*0.105f)))
            {
                g.SmoothingMode=SmoothingMode.AntiAlias;
                g.Clear(Color.Transparent);
                pen.StartCap=LineCap.Round; pen.EndCap=LineCap.Round;
                float[] heights={0.19f,0.51f,0.84f,0.51f,0.19f};
                for(int i=0;i<5;i++) {
                    float height=heights[i];
                    if(state=="Starting" && frame>=0)
                        height=0.16f+0.68f*(float)((1+Math.Sin((frame%FrameCount)*Math.PI/3-i*Math.PI/2))/2);
                    float x=size*(0.105f+0.1975f*i);
                    float y=size*height/2;
                    g.DrawLine(pen,x,size/2f-y,x,size/2f+y);
                }
                IntPtr h=bmp.GetHicon();
                try { using(var icon=Icon.FromHandle(h)) return (Icon)icon.Clone(); }
                finally { DestroyIcon(h); }
            }
        }
        public static Icon Create(string state) { return Create(state,Size,-1,true); }
    }
}
