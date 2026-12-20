#![windows_subsystem = "windows"]

use serde_json::Value;
use std::{io::{BufRead,BufReader,Write},os::windows::process::CommandExt,process::{Child,Command,Stdio},sync::Mutex};
use tauri::{Manager,ipc::Channel,menu::{Menu,MenuItem},tray::{TrayIconBuilder,TrayIconEvent,MouseButton,MouseButtonState}};

#[derive(Default)]
struct Job(Mutex<Option<Child>>,Mutex<Option<std::sync::mpsc::Sender<bool>>>);

#[tauri::command]
fn retry(job:tauri::State<Job>){
    if let Some(tx)=job.1.lock().unwrap().take(){let _=tx.send(true);}
}

fn cancel(job:&Job) {
    if let Some(p)=job.0.lock().unwrap().as_mut(){let _=p.kill();}
    if let Some(tx)=job.1.lock().unwrap().take(){let _=tx.send(false);}
}

#[tauri::command]
fn stop(job:tauri::State<Job>){cancel(&job)}

#[tauri::command]
async fn execute(app:tauri::AppHandle,request:Value,events:Channel<Value>)->Result<(),String>{
    tauri::async_runtime::spawn_blocking(move || -> Result<(),String> {
        let job=app.state::<Job>();
        let mut slot=job.0.lock().unwrap();
        if slot.is_some(){return Err("busy".into())}
        let exe=std::env::current_exe().map_err(|_|"path")?;
        let mut p=Command::new(exe.with_file_name("bin").join("astra-check.exe"))
            .arg("--interactive").creation_flags(0x08000000).stdin(Stdio::piped()).stdout(Stdio::piped())
            .spawn().map_err(|_|"helper")?;
        let mut input=p.stdin.take().unwrap();
        let output=p.stdout.take().unwrap();
        *slot=Some(p);
        drop(slot);
        let result=(|| -> Result<(),String>{
            writeln!(input,"{}",request).map_err(|_|"input")?;
            for line in BufReader::new(output).lines(){
                let ev:Value=serde_json::from_str(&line.map_err(|_|"output")?).map_err(|_|"event")?;
                let end=ev["kind"]=="end" || ev["kind"]=="error";
                if ev["kind"]=="waiting" {
                    let seconds=ev["seconds"].as_u64().ok_or("delay")?;
                    let (tx,rx)=std::sync::mpsc::channel();
                    {
                        let mut slot=job.0.lock().unwrap();
                        if slot.as_mut().unwrap().try_wait().map_err(|_|"worker")?.is_some(){return Err("interrupted".into())}
                        *job.1.lock().unwrap()=Some(tx);
                    }
                    events.send(ev).map_err(|_|"window")?;
                    let wake=rx.recv_timeout(std::time::Duration::from_secs(seconds));
                    job.1.lock().unwrap().take();
                    if matches!(wake,Ok(false)){return Err("interrupted".into())}
                    writeln!(input,"retry").map_err(|_|"input")?;
                }else{
                    events.send(ev).map_err(|_|"window")?;
                }
                if end{return Ok(())}
            }
            Err("interrupted".into())
        })();
        let mut slot=job.0.lock().unwrap();
        let mut child=slot.take().unwrap();
        if result.is_err(){let _=child.kill();}
        let _=child.wait();
        result
    }).await.map_err(|_|"worker".to_string())?
}

#[tauri::command]
fn panel(window:tauri::WebviewWindow,action:String)->tauri::Result<bool>{
    match action.as_str(){
        "drag"=>window.start_dragging()?,
        "hide"=>window.hide()?,
        "min"=>window.minimize()?,
        "pin"=>window.set_always_on_top(!window.is_always_on_top()?)?,
        _=>{}
    }
    window.is_always_on_top()
}

fn show(app:&tauri::AppHandle){
    if let Some(w)=app.get_webview_window("main"){
        let _=w.show(); let _=w.unminimize(); let _=w.set_focus();
    }
}

fn main(){
    tauri::Builder::default().manage(Job::default())
        .invoke_handler(tauri::generate_handler![execute,stop,retry,panel])
        .setup(|app|{
            let open=MenuItem::with_id(app,"open","显示 AstraCue",true,None::<&str>)?;
            let quit=MenuItem::with_id(app,"quit","退出",true,None::<&str>)?;
            let menu=Menu::with_items(app,&[&open,&quit])?;
            TrayIconBuilder::new().icon(app.default_window_icon().unwrap().clone()).tooltip("AstraCue")
                .menu(&menu).show_menu_on_left_click(false)
                .on_menu_event(|app,e|match e.id.as_ref(){
                    "open"=>show(app),
                    "quit"=>{cancel(&app.state::<Job>());app.exit(0)},
                    _=>{}
                })
                .on_tray_icon_event(|tray,event|{
                    if let TrayIconEvent::Click{button:MouseButton::Left,button_state:MouseButtonState::Up,..}=event{
                        show(tray.app_handle())
                    }
                }).build(app)?;
            Ok(())
        }).on_window_event(|w,e|if let tauri::WindowEvent::CloseRequested{api,..}=e{
            api.prevent_close();let _=w.hide();
        }).run(tauri::generate_context!()).expect("AstraCue");
}
