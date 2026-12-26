using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using ScreenMark.Studio;
namespace ScreenMark.App;
sealed class Pin : Window {
 public BitmapSource Source {get;private set;}
 public Pin(BitmapSource image,StudioController studio,Func<BitmapSource,string,bool> complete){Source=image;Title="ScreenMark";Width=Math.Min(700,image.PixelWidth);Height=Math.Min(500,image.PixelHeight);MinWidth=120;MinHeight=90;Topmost=true;var view=new System.Windows.Controls.Image{Source=image,Stretch=Stretch.Uniform};Content=view;view.MouseLeftButtonDown+=(_,e)=>{if(e.ClickCount==2){studio.EditWithResult(Source,(next,action)=>{if(action=="cancel")return true;try{if(action=="apply"){Source=next;view.Source=next;return true;}else if(complete(next,action)){Close();return true;}return false;}catch(Exception error){System.Windows.MessageBox.Show(error.Message);return false;}});}else DragMove();};KeyDown+=(_,e)=>{if(e.Key==Key.Escape)Close();};var menu=new ContextMenu();foreach(var action in new[]{"copy","save","hang"}){var key=action;var item=new MenuItem{Header=Ui.Action(key)};item.Click+=(_,_)=>{try{if(complete(Source,key)&&key=="hang")Close();}catch(Exception error){System.Windows.MessageBox.Show(error.Message);}};menu.Items.Add(item);}foreach(var opacity in new[]{1.0,.75,.5,.25}){var value=opacity;var item=new MenuItem{Header=Ui.T("透明度","Opacity")+" "+value.ToString("P0")};item.Click+=(_,_)=>Opacity=value;menu.Items.Add(item);}ContextMenu=menu;}
}
