"use strict";
const $=s=>document.querySelector(s);
const core=window.__TAURI__?.core;
const panel=action=>core?.invoke("panel",{action});
$("header").onmousedown=e=>{
  if(!e.button&&!e.target.closest("button")) panel("drag");
};
for(const id of ["min","hide"]) $("#"+id).onclick=()=>panel(id);
$("#pin").onclick=async()=>$("#pin").ariaPressed=String(await panel("pin"));
$("#eye").onclick=()=>{
  masked=!masked;
  $("#eye").ariaPressed=String(masked);
  $("#eye").title=masked?"显示账号":"隐藏账号";
  rows.forEach((a,i)=>a.name.data=display(a,i));
};
for(let i=0;i<120;i++){
  const tick=document.createElementNS("http://www.w3.org/2000/svg","path");
  tick.setAttribute("d","M0 -99V-"+(i%10?104:111));
  tick.setAttribute("transform","rotate("+i*3+")");
  $("#ticks").append(tick);
}
let rows=[], masked=false, imported=false, busy="", stopping=false;
const display=(a,i)=>masked?"账号 "+String(i+1).padStart(2,"0"):a.label;
const selected=()=>rows.filter(a=>a.check.checked);
const reasons={"HTTP 529":"上游过载","HTTP 503":"上游暂不可用","HTTP 429":"上游限流","HTTP 502":"网关连接异常","HTTP 408":"请求超时","HTTP 504":"网关超时","HTTP 524":"上游超时",overloaded:"上游过载",address:"网关地址无效，请检查 gateway.json",connection:"无法连接，请启动本机 magpie 后重试",bank:"指纹库缺失或版本不符，请重新解压完整包",inventory:"账号列表异常，请检查网关",changed:"账号状态变化，请刷新",timeout:"请求超时",incomplete:"回答不完整",evidence:"证据不足",helper:"找不到检测程序，请重新解压完整包",interrupted:"检测已中断",score:"评分失败"};
const reason=r=>reasons[r]||String(r||"未知错误");
function status(text,error=false){
  $("#status").textContent=text;
  $("#status").classList.toggle("error",error);
}
function update(){
  const count=selected().length;
  document.body.classList.toggle("busy",!!busy);
  document.body.classList.toggle("loaded",!!rows.length);
  for(const s of ["#rows","#summary","nav"]) $(s).hidden=!rows.length;
  document.querySelectorAll("nav button").forEach(b=>b.disabled=!!busy);
  for(const a of rows) a.check.disabled=!!busy||!a.supported;
  $("#run").disabled=stopping||busy==="list"||(!busy&&!!rows.length&&!count);
  $("#run").textContent=stopping?"正在停止…":busy==="list"?"正在导入…":busy?"停止测试":rows.length?"开始测试（"+count+"）":"从 magpie 导入";
  $("#note").textContent=rows.length?"每个账号发送 3 道题，可能消耗上游额度":"仅读取本机账号列表，不会自动发起测试";
}
function populate(accounts){
  const old=new Map(rows.map(a=>[a.id,a]));
  $("#rows").replaceChildren();
  rows=accounts.map((a,i)=>{
    const prev=old.get(a.id);
    const same=prev&&["off","supported","label","plan"].every(k=>prev[k]===a[k]);
    const row=document.createElement("label");
    a.check=document.createElement("input");
    a.check.type="checkbox";
    a.check.checked=a.supported&&(imported?same&&prev.check.checked:!a.off);
    a.check.onchange=update;
    const details=document.createElement("div");
    a.name=document.createTextNode(display(a,i));
    const plan=document.createElement("small");
    plan.textContent=[a.plan,a.off?"已停用":""].filter(Boolean).join(" · ");
    details.append(a.name,plan);
    a.result=same?prev.result:document.createElement("span");
    if(!same)a.result.textContent=a.supported?"待测试":"未列出 Astra";
    row.append(a.check,details,a.result);
    $("#rows").append(row);
    return a;
  });
  imported=true;
  status(rows.length?"已导入 "+rows.length+" 个账号":"未找到 Codex 账号，请检查 magpie");
  update();
}
for(const b of document.querySelectorAll("[data-pick]"))b.onclick=()=>{
  for(const a of rows)a.check.checked=a.supported&&(b.dataset.pick==="all"||b.dataset.pick==="off"&&a.off);
  update();
};
const verdict={match:"匹配",mismatch:"不匹配",unknown:"待确认"};
let countdown;
function clearWait(){
  clearInterval(countdown);
  $("#retry").hidden=true;
  document.body.classList.remove("waiting");
}
function showWait(e,a){
  const deadline=Date.now()+1000*e.seconds;
  document.body.classList.add("waiting");
  $("#retry").hidden=false;
  $("#retry").disabled=false;
  status(reason(e.reason)+"，将自动重试第 "+e.question+" 题");
  $("#note").textContent="保留已完成的题目。重试可能额外消耗额度";
  const tick=()=>{
    const left=Math.max(0,Math.ceil((deadline-Date.now())/1000));
    const clock=[Math.floor(left/60),left%60].map(n=>String(n).padStart(2,"0")).join(":");
    a.result.textContent=left?clock+" 后重试":"准备重试…";
  };
  tick();
  countdown=setInterval(tick,500);
}
$("#retry").onclick=async()=>{
  $("#retry").disabled=true;
  try{await core.invoke("retry")}catch{$("#retry").disabled=false;status("立即重试失败，仍会按时重试",true)}
};
async function execute(action){
  if(busy)return;
  busy=action;
  update();
  const picks=selected().map(({id,off})=>({id,off}));
  let done=0,active;
  if(action==="check"){
    for(const k of Object.keys(verdict))$("#"+k).textContent="0";
    $("#arc").setAttribute("stroke-dasharray","0 100");
  }
  status(action==="list"?"正在读取账号…":"正在加载指纹库…");
  try{
    const events=new core.Channel();
    events.onmessage=e=>{
      if(stopping)return;
      if(e.kind==="accounts")return populate(e.accounts||[]);
      if(e.kind==="error")return status(reason(e.reason),true);
      if(e.kind==="end")return;
      const a=rows.find(a=>a.id===e.id);
      if(!a)return;
      if(e.kind==="waiting")return showWait(e,a);
      if(e.kind==="progress"){
        clearWait();
        update();
        active=a;
        a.result.className="";
        a.result.textContent="第 "+e.question+" / 3 题";
        a.result.scrollIntoView({block:"nearest"});
        status((e.retried?"正在重试 ":"正在检测 ")+(done+1)+" / "+picks.length);
      }else if(verdict[e.kind]){
        active=null;
        const detail=e.reason?(e.retried?"重试后 · ":"")+reason(e.reason):e.kind==="mismatch"?e.prediction:"";
        a.result.className=e.kind;
        a.result.textContent=[verdict[e.kind],detail,new Date().toTimeString().slice(0,5)].filter(Boolean).join(" · ");
        $("#"+e.kind).textContent++;
        $("#arc").setAttribute("stroke-dasharray",(100*++done/picks.length)+" 100");
        status("已完成 "+done+" / "+picks.length);
      }
    };
    await core.invoke("execute",{request:{action,selected:picks},events});
  }catch(err){status(reason(err),true)}
  finally{
    clearWait();
    if(active)active.result.textContent="已中断";
    if(stopping)status("已停止，已发送的请求仍可能计费");
    busy="";stopping=false;update();
  }
}
$("#refresh").onclick=()=>execute("list");
$("#run").onclick=async()=>{
  if(!busy)return execute(rows.length?"check":"list");
  stopping=true;clearWait();update();
  try{await core.invoke("stop")}catch{stopping=false;update();status("未能停止，请重试",true)}
};
