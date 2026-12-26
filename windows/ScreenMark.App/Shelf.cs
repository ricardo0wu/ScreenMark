using System;
using System.IO;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using ScreenMark.Core;
namespace ScreenMark.App;
sealed class Shelf : Window
{
    record Layout(double Left, double Top, bool Collapsed);
    readonly Store store;
    readonly StackPanel cards = new HangingPanel() { Orientation = Orientation.Horizontal };
    readonly Action<string> edit;
    readonly Dictionary<string,MediaElement> videos=new();
    string? moving;
    bool cancelled;
    public Shelf(Store store, Action<string> edit)
    {
        this.store = store; this.edit = edit;
        Title = Ui.T("ScreenMark · 晾衣架","Clothesline");
        Width = 720; Height = 300; MinWidth = 380; MinHeight = 80; Topmost = true; SizeToContent=SizeToContent.Height;
        Background = new SolidColorBrush(Color.FromRgb(30, 34, 43));
        SourceInitialized += (_, _) => HwndSource.FromHwnd(new WindowInteropHelper(this).Handle).AddHook(MoveHook);
        var root = new DockPanel(); var bar = new WrapPanel();
        void ActionButton(string title, Action action)
        {
            var button = new Button { Content = Ui.Symbol(title), ToolTip=title=="⧉"?Ui.T("复制全部","Copy all"):title=="⌃"?Ui.T("折叠","Collapse"):Ui.T("收衣","Collect"), Background=Brushes.Transparent,Foreground=Brushes.White,BorderThickness=new Thickness(0), Margin = new Thickness(6), Padding = new Thickness(9, 5, 9, 5) };
            button.Click += (_, _) => { try { action(); } catch (Exception error) { System.Windows.MessageBox.Show(error.Message, "ScreenMark"); } };
            bar.Children.Add(button);
        }
        ActionButton("⧉", () =>
        {
            if (store.Items.Count == 0) return;
            var list = new System.Collections.Specialized.StringCollection(); list.AddRange(store.Items.ToArray());
            System.Windows.Clipboard.SetFileDropList(list);
        });
        ActionButton("⌃", () => cards.Visibility = cards.Visibility == Visibility.Collapsed ? Visibility.Visible : Visibility.Collapsed);
        ActionButton("⌫", () => { foreach (var path in store.Items.ToArray()) Remove(path); Refresh(); });
        DockPanel.SetDock(bar, Dock.Top); root.Children.Add(bar);

        root.Children.Add(new ScrollViewer { Content = cards, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled });
        Content = root;
        KeyDown += (_, e) => { if (e.Key == Key.Escape && moving == null) Close(); };
        PreviewKeyDown += (_, e) => { if (e.Key == Key.Escape && moving != null) { cancelled = true; moving = null; e.Handled = true; } };
        var layoutPath = Path.Combine(store.RootPath, "shelf-layout.json");
        try
        {
            if (File.Exists(layoutPath) && System.Text.Json.JsonSerializer.Deserialize<Layout>(File.ReadAllText(layoutPath)) is {} layout)
            { Left = layout.Left; Top = layout.Top; cards.Visibility = layout.Collapsed ? Visibility.Collapsed : Visibility.Visible; }
        }
        catch { }
        Closed += (_, _) => {foreach(var video in videos.Values){video.Close();video.Source=null;}videos.Clear(); try { AtomicJson.Write(layoutPath, new Layout(Left, Top, cards.Visibility == Visibility.Collapsed)); } catch { } };
        Refresh();
    }
    void Remove(string path)
    {
        var position=store.Items.IndexOf(path);
        if(videos.Remove(path,out var video)){video.Stop();video.Close();video.Source=null;}
        store.Remove(path);
        try {if (store.IsManaged(path) && File.Exists(path))
            Microsoft.VisualBasic.FileIO.FileSystem.DeleteFile(path, Microsoft.VisualBasic.FileIO.UIOption.OnlyErrorDialogs, Microsoft.VisualBasic.FileIO.RecycleOption.SendToRecycleBin);}
        catch{store.Items.Insert(Math.Clamp(position,0,store.Items.Count),path);store.Save();throw;}

    }
    nint MoveHook(nint h, int message, nint w, nint l, ref bool handled)
    {
        if (message == 0x231 && cards.Visibility == Visibility.Visible) cards.Visibility = Visibility.Hidden;
        if (message == 0x232 && cards.Visibility == Visibility.Hidden) cards.Visibility = Visibility.Visible;
        return 0;
    }
    public void Refresh()
    {
        foreach(var video in videos.Values){video.Stop();video.Close();video.Source=null;}videos.Clear();
        cards.Children.Clear(); int index = 0;
        if(store.Items.Count==0){cards.Children.Add(new Border{Margin=new Thickness(15,20,15,20),Child=new TextBlock{Text=Ui.T("暂无挂起的截图或视频","No screenshots or videos yet"),Foreground=Brushes.LightGray}});return;}
        foreach (var path in store.Items.ToArray())
        {
            var panel = new StackPanel { Width = 168, Margin = new Thickness(9) };
            var border = new Border { Child = panel, Background = Brushes.WhiteSmoke, VerticalAlignment = VerticalAlignment.Top, CornerRadius = new CornerRadius(9), Margin = new Thickness(9, 24 + 12 * Math.Sin(index++ * .65), 9, 12), AllowDrop = true };
            var clip = new Border { Width = 14, Height = 22, Background = Brushes.BurlyWood, BorderBrush = Brushes.SaddleBrown, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(2), HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, -16, 0, 6) };
            panel.Children.Add(clip);
            if (path.EndsWith(".png", StringComparison.OrdinalIgnoreCase))
            {
                var preview = new System.Windows.Controls.Image { Width = 168, Height = 104, Stretch = Stretch.Uniform };
                try { var thumbnail=ImageFiles.Load(path,336);preview.Height=Math.Clamp(168d*thumbnail.PixelHeight/thumbnail.PixelWidth,72,140);preview.Source = thumbnail; } catch { }
                var hover=new ToolTip{Content=Ui.T("预览原图","Preview original"),Padding=new Thickness(5)};
                hover.Opened+=(_,_)=>{try{var full=new System.Windows.Controls.Image{Source=ImageFiles.Load(path),MaxWidth=800,MaxHeight=600,Stretch=Stretch.Uniform};RenderOptions.SetBitmapScalingMode(full,BitmapScalingMode.HighQuality);hover.Content=full;}catch{hover.Content=Ui.T("原图不可用","Original unavailable");}};
                hover.Closed+=(_,_)=>hover.Content=Ui.T("预览原图","Preview original");preview.ToolTip=hover;
                panel.Children.Add(preview);
            }
            else if (path.EndsWith(".mp4", StringComparison.OrdinalIgnoreCase))
            {
                var preview = new MediaElement { Source = new Uri(path), Width = 168, Height = 104, IsMuted = true, Volume = 0, LoadedBehavior = MediaState.Manual, UnloadedBehavior = MediaState.Close };
                videos[path]=preview;preview.Loaded += (_, _) => preview.Play(); preview.MediaOpened += (_, _) => preview.Pause(); preview.Unloaded += (_, _) => preview.Close(); panel.Children.Add(preview);
            }
            var open = new Button { Background=Brushes.Transparent,BorderThickness=new Thickness(0),Foreground=Brushes.SlateGray,Content = new TextBlock { Text = (path.EndsWith(".mp4")?Ui.T("视频","Video"):Ui.T("截图","Screenshot"))+" · "+File.GetLastWriteTime(path).ToString("MM-dd HH:mm"), TextTrimming = TextTrimming.CharacterEllipsis }, Margin = new Thickness(0, 8, 0, 6), Padding = new Thickness(4), ToolTip = Ui.T("编辑或打开","Edit or open") };
            open.Click += (_, _) => { try { edit(path); } catch (Exception error) { System.Windows.MessageBox.Show(error.Message); } }; panel.Children.Add(open);
            Point start = new(); border.PreviewMouseLeftButtonDown += (_, e) => start = e.GetPosition(border);
            border.PreviewMouseMove += (_, e) =>
            {
                if (e.LeftButton != MouseButtonState.Pressed || (e.GetPosition(border) - start).Length <= SystemParameters.MinimumHorizontalDragDistance) return;
                moving = path; cancelled = false;
                try { DragDrop.DoDragDrop(border, new System.Windows.DataObject(System.Windows.DataFormats.FileDrop, new[] { path }), DragDropEffects.Copy | DragDropEffects.Move); }
                finally { moving = null; }
            };
            border.Drop += (_, e) =>
            {
                if (moving == null || cancelled || moving == path) return;
                try { store.Move(store.Items.IndexOf(moving), store.Items.IndexOf(path)); Refresh(); e.Handled = true; }
                catch (Exception error) { System.Windows.MessageBox.Show(error.Message); }
            };
            var actions = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Center };
            var up = new Button { Content = Ui.Symbol("←",Brushes.SlateGray), Background=Brushes.Transparent,BorderThickness=new Thickness(0), Margin = new Thickness(3), Padding = new Thickness(9, 3, 9, 3) };
            up.Click += (_, _) => { var i = store.Items.IndexOf(path); if (i > 0) { store.Move(i, i - 1); Refresh(); } }; actions.Children.Add(up);
            var remove = new Button { Content = Ui.Symbol("⌫",Brushes.SlateGray), ToolTip=Ui.T("收衣","Remove"), Background=Brushes.Transparent,BorderThickness=new Thickness(0), Margin = new Thickness(3), Padding = new Thickness(6, 3, 6, 3) };
            remove.Click += (_, _) => { try { Remove(path); Refresh(); } catch (Exception error) { System.Windows.MessageBox.Show(error.Message); } }; actions.Children.Add(remove);
            panel.Children.Add(actions); cards.Children.Add(border);
        }
    }
}
sealed class HangingPanel : StackPanel {
 protected override void OnRender(DrawingContext dc){base.OnRender(dc);var points=new List<Point>();foreach(Border card in Children){if(card.Child is StackPanel panel && panel.Children.Count>0 && panel.Children[0] is FrameworkElement clip)points.Add(clip.TranslatePoint(new Point(clip.ActualWidth/2,3),this));}if(points.Count==0)return;var shape=new StreamGeometry();using(var c=shape.Open()){c.BeginFigure(new Point(0,points[0].Y-8),false,false);Point previous=new(0,points[0].Y-8);foreach(var p in points){var middle=(previous.X+p.X)/2;c.BezierTo(new Point(middle,previous.Y),new Point(middle,p.Y),p,true,false);previous=p;}c.LineTo(new Point(ActualWidth,previous.Y-8),true,false);}dc.DrawGeometry(null,new Pen(new SolidColorBrush(Color.FromRgb(183,146,102)),2),shape);}
}
