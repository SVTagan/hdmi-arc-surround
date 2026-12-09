// SPDX-License-Identifier: GPL-3.0-only
// Copyright (C) 2026 SVTagan
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;
using System.Runtime.InteropServices;
using Microsoft.Win32;

namespace HdmiArcSurround
{
    public sealed class TrayMenu : ContextMenuStrip
    {
        private readonly Font normal, title;
        private readonly FluentTrayRenderer painter=new FluentTrayRenderer();
        [DllImport("dwmapi.dll")] private static extern int DwmSetWindowAttribute(IntPtr hwnd,int attr,ref int value,int size);

        public static bool DarkShell {
            get {
                try {
                    object v=Registry.GetValue(@"HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize","SystemUsesLightTheme",1);
                    return v is int && (int)v==0;
                } catch { return false; }
            }
        }
        public TrayMenu()
        {
            normal=new Font("Segoe UI Variable Text",10f);
            if(!normal.FontFamily.Name.StartsWith("Segoe UI Variable",StringComparison.OrdinalIgnoreCase)) {
                normal.Dispose();
                normal=new Font("Segoe UI",10f);
            }
            title=new Font(normal,FontStyle.Bold);
            Font=normal;
            Padding=new Padding(5,6,5,6);
            ShowImageMargin=true;
            ShowCheckMargin=false;
            ImageScalingSize=new Size(16,16);
            Renderer=painter;
            DropShadowEnabled=true;
            Opening+=(s,e)=>ApplyTheme();
            Opened+=(s,e)=> {
                try { int corner=2; DwmSetWindowAttribute(Handle,33,ref corner,4); }
                catch(DllNotFoundException) {} catch(EntryPointNotFoundException) {}
            };
            ApplyTheme();
        }
        public void AddHeader(string caption,string status)
        {
            var h=new ToolStripMenuItem(caption);
            h.Tag="Title"; h.Enabled=false; h.Font=title;
            Items.Add(h);
            var info=new ToolStripMenuItem(status);
            info.Tag="Status"; info.Enabled=false;
            Items.Add(info);
        }
        public void SetGlyph(ToolStripMenuItem item,string glyph)
        {
            item.Tag=glyph;
        }
        public void ApplyTheme()
        {
            painter.Dark=DarkShell;
            painter.HighContrast=SystemInformation.HighContrast;
            BackColor=painter.Background;
            ForeColor=painter.Foreground;
            foreach(ToolStripItem item in Items) {
                item.ForeColor=item.Enabled || (string)item.Tag=="Title" ? painter.Foreground:painter.Muted;
                if(item is ToolStripMenuItem) {
                    item.Padding=new Padding(2,5,12,5);
                    item.Margin=new Padding(1,1,1,1);
                }
            }
            Invalidate();
        }
        protected override void Dispose(bool disposing)
        {
            base.Dispose(disposing);
            if(disposing) { normal.Dispose(); title.Dispose(); }
        }
    }

    internal sealed class FluentTrayRenderer : ToolStripProfessionalRenderer
    {
        public bool Dark, HighContrast;
        public Color Background {get{return HighContrast?SystemColors.Menu:Dark?Color.FromArgb(40,40,40):Color.FromArgb(250,250,250);}}
        public Color Foreground {get{return HighContrast?SystemColors.MenuText:Dark?Color.FromArgb(243,243,243):Color.FromArgb(32,32,32);}}
        public Color Muted {get{return HighContrast?SystemColors.GrayText:Dark?Color.FromArgb(166,166,166):Color.FromArgb(110,110,110);}}
        private Color Line {get{return HighContrast?SystemColors.MenuText:Dark?Color.FromArgb(66,66,66):Color.FromArgb(221,221,221);}}
        private Color Hover {get{return HighContrast?SystemColors.Highlight:Dark?Color.FromArgb(57,57,57):Color.FromArgb(234,234,234);}}
        protected override void OnRenderToolStripBackground(ToolStripRenderEventArgs e)
        { using(var b=new SolidBrush(Background)) e.Graphics.FillRectangle(b,e.AffectedBounds); }
        protected override void OnRenderImageMargin(ToolStripRenderEventArgs e) {}
        protected override void OnRenderToolStripBorder(ToolStripRenderEventArgs e)
        {
            using(var p=new Pen(Line)) e.Graphics.DrawRectangle(p,0,0,e.ToolStrip.Width-1,e.ToolStrip.Height-1);
        }
        protected override void OnRenderMenuItemBackground(ToolStripItemRenderEventArgs e)
        {
            if(!e.Item.Selected || !e.Item.Enabled) return;
            var r=new Rectangle(2,1,e.Item.Width-4,e.Item.Height-2);
            if(r.Width<9 || r.Height<9) return;
            using(var path=new GraphicsPath())
            using(var brush=new SolidBrush(Hover)) {
                int d=8;
                path.AddArc(r.X,r.Y,d,d,180,90); path.AddArc(r.Right-d,r.Y,d,d,270,90);
                path.AddArc(r.Right-d,r.Bottom-d,d,d,0,90); path.AddArc(r.X,r.Bottom-d,d,d,90,90);
                path.CloseFigure();
                var prev=e.Graphics.SmoothingMode;
                e.Graphics.SmoothingMode=SmoothingMode.AntiAlias;
                e.Graphics.FillPath(brush,path);
                e.Graphics.SmoothingMode=prev;
            }
        }
        protected override void OnRenderSeparator(ToolStripSeparatorRenderEventArgs e)
        { using(var p=new Pen(Line)) e.Graphics.DrawLine(p,8,e.Item.Height/2,e.Item.Width-8,e.Item.Height/2); }
        protected override void OnRenderItemText(ToolStripItemTextRenderEventArgs e)
        {
            e.TextColor=e.Item.Enabled || (string)e.Item.Tag=="Title"?Foreground:Muted;
            if(HighContrast && e.Item.Enabled && e.Item.Selected) e.TextColor=SystemColors.HighlightText;
            base.OnRenderItemText(e);
            var m=e.Item as ToolStripMenuItem;
            if(m!=null) DrawGlyph(m,e);
        }
        // Use the same vertical layout rectangle as the native text renderer.
        internal static float GlyphTop(Rectangle textBounds)
        { return textBounds.Y+(textBounds.Height-16)/2f; }
        private void DrawGlyph(ToolStripMenuItem m,ToolStripItemTextRenderEventArgs e)
        {
            string symbol=(string)m.Tag;
            if(symbol=="Toggle" && !m.Checked) return;
            if(symbol!="Play" && symbol!="Stop" && symbol!="Toggle" && symbol!="Settings" && symbol!="Log" && symbol!="Update" && symbol!="Exit") return;
            Color ink=m.Enabled?Foreground:Muted;
            if(HighContrast && m.Enabled && m.Selected) ink=SystemColors.HighlightText;
            var g=e.Graphics;
            var saved=g.Save();
            try {
                g.SmoothingMode=SmoothingMode.AntiAlias;
                g.TranslateTransform(8,GlyphTop(e.TextRectangle));
                using(var p=new Pen(ink,1.5f)) {
                    p.StartCap=LineCap.Round; p.EndCap=LineCap.Round; p.LineJoin=LineJoin.Round;
                    switch(symbol) {
                        case "Play": g.DrawPolygon(p,new[]{new Point(4,2),new Point(13,8),new Point(4,14)}); break;
                        case "Stop": g.DrawRectangle(p,3,3,10,10); break;
                        case "Toggle": g.DrawLines(p,new[]{new Point(2,8),new Point(6,12),new Point(14,4)}); break;
                        case "Settings":
                            g.DrawEllipse(p,3,3,10,10); g.DrawEllipse(p,6,6,4,4);
                            g.DrawLine(p,8,1,8,3); g.DrawLine(p,8,13,8,15);
                            g.DrawLine(p,1,8,3,8); g.DrawLine(p,13,8,15,8); break;
                        case "Log": g.DrawRectangle(p,3,1,10,14); g.DrawLine(p,5,5,11,5); g.DrawLine(p,5,8,11,8); g.DrawLine(p,5,11,9,11); break;
                        case "Update":
                            g.DrawArc(p,2,2,12,12,35,275);
                            g.DrawLines(p,new[]{new Point(10,5),new Point(14,5),new Point(14,1)}); break;
                        case "Exit":
                            g.DrawLines(p,new[]{new Point(7,2),new Point(2,2),new Point(2,14),new Point(7,14)});
                            g.DrawLine(p,6,8,14,8); g.DrawLines(p,new[]{new Point(11,5),new Point(14,8),new Point(11,11)}); break;
                    }
                }
            } finally { g.Restore(saved); }
        }
        protected override void OnRenderItemCheck(ToolStripItemImageRenderEventArgs e) {}
        protected override void OnRenderItemImage(ToolStripItemImageRenderEventArgs e) {}
    }
}
