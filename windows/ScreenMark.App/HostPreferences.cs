using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using ScreenMark.Core;
namespace ScreenMark.App;
sealed class HostPreferences:Window {
 public ComboBox Command {get;} public TextBox Key {get;} public CheckBox Startup {get;} public CheckBox Toolbar {get;} public ComboBox LanguageChoice {get;} public Button Save {get;}
 public CheckBox AutoSave {get;} public CheckBox AutoEdit {get;} public CheckBox AutoCopy {get;} public TextBox Screenshots {get;} public TextBox Recordings {get;}
 public HostPreferences(Settings settings,IEnumerable<string> commands){Title=Ui.T("ScreenMark 偏好设置","ScreenMark Preferences");Width=470;MaxHeight=740;SizeToContent=SizeToContent.Height;Background=new SolidColorBrush(Color.FromRgb(246,247,250));FontFamily=new FontFamily("Segoe UI");FontSize=13;
 var panel=new StackPanel{Margin=new Thickness(22)};Content=new ScrollViewer{Content=panel,VerticalScrollBarVisibility=ScrollBarVisibility.Auto};
 void Label(string text)=>panel.Children.Add(new TextBlock{Text=text,Margin=new Thickness(0,10,0,5)});
 CheckBox Check(string text,bool value){var box=new CheckBox{Content=text,IsChecked=value,Margin=new Thickness(0,7,0,7)};panel.Children.Add(box);return box;}
 Label(Ui.T("快捷键动作","Shortcut action"));Command=new ComboBox{ItemsSource=commands.Select(id=>new {Id=id,Label=Ui.Action(id)}).ToArray(),DisplayMemberPath="Label",SelectedValuePath="Id",SelectedIndex=0,Padding=new Thickness(5)};panel.Children.Add(Command);
 Key=new TextBox{Margin=new Thickness(0,8,0,0),Padding=new Thickness(6)};panel.Children.Add(Key);void Update(){Key.Text=settings.Shortcuts.TryGetValue((string)Command.SelectedValue,out var binding)?binding.ToString():"";}Command.SelectionChanged+=(_,_)=>Update();Update();
 panel.Children.Add(new TextBlock{Text=Ui.T("Ctrl+Alt+2 或 Ctrl+Shift+F8；留空禁用","Ctrl+Alt+2 or Ctrl+Shift+F8; blank disables"),TextWrapping=TextWrapping.Wrap,Foreground=Brushes.DimGray,Margin=new Thickness(0,5,0,8)});
 Startup=Check(DataPaths.IsolatedRoot==null?Ui.T("登录时启动","Launch at login"):Ui.T("登录时启动（隔离测试，不修改系统）","Launch at login (isolated test only)"),settings.LaunchAtLogin);Toolbar=Check(Ui.T("启动时显示浮动工具条","Show floating toolbar at startup"),settings.ToolbarVisible);
 AutoSave=Check(Ui.T("截图后自动保留 PNG","Automatically save captured PNG"),settings.AutoSaveScreenshots);AutoEdit=Check(Ui.T("截图后直接进入标注","Open captures in editor"),settings.AutoEditCapture);AutoCopy=Check(Ui.T("录制完成复制 MP4 文件","Copy MP4 file after recording"),settings.RecordingAutoCopy);
 Label(Ui.T("截图目录（留空使用默认目录）","Screenshot folder (blank uses default)"));Screenshots=new TextBox{Text=settings.ScreenshotDirectory,Padding=new Thickness(6)};panel.Children.Add(Screenshots);
 Label(Ui.T("录屏目录（留空使用默认目录）","Recording folder (blank uses default)"));Recordings=new TextBox{Text=settings.RecordingDirectory,Padding=new Thickness(6)};panel.Children.Add(Recordings);
 Label(Ui.T("语言（重启后生效）","Language (restart to apply)"));LanguageChoice=new ComboBox{ItemsSource=new[]{new {Id="auto",Label=Ui.T("跟随系统","System")},new {Id="zh",Label=Ui.T("简体中文","Chinese")},new {Id="en",Label=Ui.T("英语","English")}},DisplayMemberPath="Label",SelectedValuePath="Id",SelectedValue=settings.Language,Padding=new Thickness(5)};panel.Children.Add(LanguageChoice);
 Save=new Button{Content=Ui.T("保存偏好","Save preferences"),Background=new SolidColorBrush(Color.FromRgb(32,113,161)),Foreground=Brushes.White,BorderThickness=new Thickness(0),Padding=new Thickness(15,9,15,9),Margin=new Thickness(0,18,0,0)};panel.Children.Add(Save);
 }
}
