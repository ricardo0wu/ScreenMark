using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
namespace ScreenMark.App;
static class Ui {
 public static bool Chinese {get;set;}
 public static string T(string zh,string en)=>Chinese?zh:en;
 public static string Action(string key)=>key switch {"preferences"=>T("偏好设置","Preferences"),"toolbar"=>T("浮动工具条","Floating toolbar"),"sizeUp"=>T("调大效果","Increase effect size"),"sizeDown"=>T("调小效果","Decrease effect size"),"toggleControls"=>T("显示或隐藏绘制工具","Show or hide drawing tools"),"togglePassthrough"=>T("切换鼠标穿透","Toggle mouse passthrough"),"copy"=>T("复制","Copy"),"save"=>T("保存","Save"),"pin"=>T("贴图","Pin"),"hang"=>T("挂架","Hang"),"capture"=>T("区域截图","Capture region"),"fullScreen"=>T("全桌面截图","Capture desktop"),"recordRegion"=>T("区域录制","Record region"),"stopRecording"=>T("停止录制","Stop recording"),"clothesline"=>T("晾衣架","Clothesline"),"restorePin"=>T("恢复贴图","Restore pin"),"draw"=>T("桌面标注","Draw"),"whiteboard"=>T("白板","Whiteboard"),"highlight"=>T("鼠标高亮","Highlight"),"laser"=>T("激光笔","Laser"),"spotlight"=>T("聚光灯","Spotlight"),"magnifier"=>T("放大镜","Magnifier"),"guide"=>T("快捷键","Guide"),"keystrokes"=>T("按键显示","Keystrokes"),_=>key};
 public static string Hint(string key)=>Action(key)+(key switch {"sizeUp"=>" · Ctrl++","sizeDown"=>" · Ctrl+-","toggleControls"=>" · Ctrl+F10","togglePassthrough"=>" · Ctrl+F11",_=>""});
 public static FrameworkElement Symbol(string icon,Brush? color=null){var path=icon switch {
 "⚙"=>"M12,5 A7,7 0 1 1 11.99,5 M12,9 A3,3 0 1 1 11.99,9 M12,1 L12,5 M12,19 L12,23 M1,12 L5,12 M19,12 L23,12 M4,4 L7,7 M17,17 L20,20 M4,20 L7,17 M17,7 L20,4",
 "✎"=>"M4,20 L7,13 17,3 22,8 12,18 Z M7,13 L12,18 M16,4 L21,9",
 "◉"=>"M12,2 A10,10 0 1 1 11.99,2 M12,7 A5,5 0 1 1 11.99,7",
 "•"=>"M12,8 A4,4 0 1 1 11.99,8 M2,12 L5,12 M19,12 L22,12",
 "◐"=>"M12,2 A10,10 0 1 1 11.99,2 M12,2 L12,22 M3,12 L12,12",
 "⌕"=>"M10,2 A8,8 0 1 1 9.99,2 M16,16 L23,23",
 "▣"=>"M2,3 L22,3 22,19 2,19 Z M8,23 L16,23 M12,19 L12,23",
 "▤"=>"M2,3 L22,3 22,21 2,21 Z M2,7 L22,7 M6,12 L18,12",
 "▧"=>"M2,8 L2,2 8,2 M16,2 L22,2 22,8 M22,16 L22,22 16,22 M8,22 L2,22 2,16",
 "●"=>"M12,3 A9,9 0 1 1 11.99,3",
 "⌁"=>"M1,4 C7,10 17,10 23,4 M5,7 L5,18 12,18 12,8 M15,8 L15,18 22,18 22,6",
 "⌨"=>"M1,5 L23,5 23,19 1,19 Z M5,9 L7,9 M11,9 L13,9 M17,9 L19,9 M5,13 L7,13 M10,15 L18,15",
 "−"=>"M3,12 L21,12", "+"=>"M3,12 L21,12 M12,3 L12,21",
 "☰"=>"M3,5 L21,5 M3,12 L21,12 M3,19 L21,19",
 "↗"=>"M4,20 L20,4 M8,4 L20,4 20,16", "×"=>"M5,5 L19,19 M5,19 L19,5",
 "⧉"=>"M7,2 L21,2 21,17 7,17 Z M3,7 L3,22 16,22",
 "⌃"=>"M3,16 L12,7 21,16", "⌫"=>"M7,6 L22,6 22,19 7,19 1,12 Z M11,9 L18,16 M11,16 L18,9", "←"=>"M20,12 L3,12 10,5 M3,12 L10,19", _=>null};
 if(path==null)return new TextBlock{Text=icon,Foreground=color??Brushes.White,FontSize=17};var pen=new Pen(color??Brushes.White,1.7){StartLineCap=PenLineCap.Round,EndLineCap=PenLineCap.Round,LineJoin=PenLineJoin.Round};return new Image{Source=new DrawingImage(new GeometryDrawing(icon=="●"?Brushes.IndianRed:null,pen,Geometry.Parse(path))),Width=18,Height=18,Stretch=Stretch.Uniform};}
 public static Button Icon(string icon,string hint,System.Action action){var b=new Button{Content=Symbol(icon),ToolTip=hint,Width=32,Height=30,Margin=new Thickness(2),Background=Brushes.Transparent,Foreground=Brushes.White,BorderThickness=new Thickness(0),FontSize=17};b.Click+=(_,_)=>{try{action();}catch(System.Exception error){MessageBox.Show(error.Message,"ScreenMark");}};return b;}
}
