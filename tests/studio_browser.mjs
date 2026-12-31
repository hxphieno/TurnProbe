import {spawn} from "node:child_process";
import {mkdtempSync,writeFileSync,rmSync,accessSync,constants,mkdirSync} from "node:fs";
import {pathToFileURL} from "node:url";
import {resolve} from "node:path";
import assert from "node:assert/strict";
import {setTimeout as pause} from "node:timers/promises";
// Only launch a fresh, isolated browser. Never attach to a running user profile.
const executable = process.env.CHROME_BIN || (process.platform==="darwin"
  ? "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" : "/usr/bin/google-chrome");
accessSync(executable,constants.X_OK);
accessSync("_build/studio/TurnProbe.html",constants.R_OK);
mkdirSync(".tools/tmp",{recursive:true});
const tmp=mkdtempSync(resolve(".tools/tmp/browser-"));
const child=spawn(executable,
 ["--user-data-dir="+tmp,"--headless=new","--disable-background-networking","--disable-gpu","--disable-sync","--disable-component-update","--disable-extensions","--no-first-run","--no-default-browser-check","--remote-debugging-pipe","about:blank"],
 {stdio:["ignore","ignore","ignore","pipe","pipe"]});
const closed=new Promise(ok=>child.once("exit",ok));
const prompts=new Map(), requests=[], errors=[];
let sessionId, next=0, buf="";
child.stdio[4].setEncoding("utf8").on("data",data=>{
  buf+=data;
  for(let ix;(ix=buf.indexOf("\0"))>=0;){
    const obj=JSON.parse(buf.slice(0,ix)); buf=buf.slice(ix+1);
    if(obj.id){prompts.get(obj.id)?.(obj); prompts.delete(obj.id);}
    if(obj.method==="Network.requestWillBeSent" && /^https?:/.test(obj.params.request.url))requests.push(obj.params.request.url);
    if(obj.method==="Runtime.exceptionThrown")errors.push(obj.params.exceptionDetails.text);
    if(obj.method==="Log.entryAdded" && obj.params.entry.level==="error")errors.push(obj.params.entry.text.slice(0,140));
  }
});
const call=async(method,params={})=>new Promise((ok,fail)=>{
  const id=++next;
  prompts.set(id,obj=>obj.error?fail(Error(obj.error.message)):ok(obj.result));
  child.stdio[3].write(JSON.stringify({id,sessionId,method,params})+"\0");
});
const evaluate=async expression=>{
  const result=await call("Runtime.evaluate",{expression,returnByValue:true,awaitPromise:true});
  if(result.exceptionDetails) throw Error(result.exceptionDetails.exception.description);
  return result.result.value;
};
const wait=async expr=>{
  for(let i=0;i<60;i++){if(await evaluate(expr))return;await pause(45)}
  throw Error(expr+" failed; "+await evaluate("document.body.innerText.slice(0,350)")+" "+errors);
};
const screen=async(name,w,h)=>{
  await call("Emulation.setDeviceMetricsOverride",{width:w,height:h,deviceScaleFactor:1,mobile:false});
  await pause(100);
  if (process.argv.includes("--screenshots")) {
    const image=await call("Page.captureScreenshot",{format:"png",captureBeyondViewport:true});
    writeFileSync("_build/studio/"+name+".png",Buffer.from(image.data,"base64"));
  }
  assert.equal(await evaluate("document.documentElement.scrollWidth<=innerWidth"),true);
};
const click=async selector=>{
  const [x,y]=await evaluate('(()=>{const a=document.querySelector('+JSON.stringify(selector)+');a.scrollIntoView({block:"center"}); const r=a.getBoundingClientRect();return [r.x+r.width/2,r.y+r.height/2]})()');
  for(const type of ["mousePressed","mouseReleased"])await call("Input.dispatchMouseEvent",{type,x,y,button:"left",clickCount:1});
};
const ready=()=>wait("document.querySelector('.advice')");
const run=async()=>{
 const t=await call("Target.getTargets");
 sessionId=(await call("Target.attachToTarget",{targetId:t.targetInfos.find(t=>t.type==="page").targetId,flatten:true})).sessionId;
 for(const method of ["Page.enable","Runtime.enable","Log.enable","Network.enable"])await call(method);
 await call("Page.navigate",{url:pathToFileURL(resolve("_build/studio/TurnProbe.html")).href});
 await ready();
 console.log("initial",await evaluate("document.querySelector('#comparison').innerText"));
 await screen("desktop",1280,850);
 await screen("mobile",390,844);
 await screen("tablet",950,820);
 await screen("laptop",1440,900);
 if(process.argv.includes("--smoke")) return;
 await tests();
};
let timeout;
const deadline = new Promise((_,reject)=>{
  timeout=setTimeout(()=>reject(Error("Browser test timeout")),30000);
});
try {
 await Promise.race([run(),deadline,closed.then(()=>{throw Error("Browser exited early")})]); assert.deepEqual(errors,[]);assert.deepEqual(requests,[]);
 console.log("Page errors 0; HTTP(S) requests 0");
} finally {
  clearTimeout(timeout);
  child.kill("SIGTERM");await closed;
  rmSync(tmp,{recursive:true,force:true});
}
async function tests(){
 const body=async()=>evaluate('document.body.innerText');
 async function textcheck(s){await wait("document.body.innerText.includes("+JSON.stringify(s)+")");}
 const tempfile=(name,bytes)=>{const path=tmp+"/"+name;writeFileSync(path,bytes); return path};
 const loadFile=async (path,format="standard")=>{
  await click("#open");
  await evaluate('document.querySelector("#format").value='+JSON.stringify(format));
  const {root}=await call("DOM.getDocument");
  const {nodeId}=await call("DOM.querySelector",{nodeId:root.nodeId,selector:"#file"});
  await call("DOM.setFileInputFiles",{nodeId,files:[path]});
  await click("#load");
 };
 const paste=async (s,format="standard")=>{
  await click("#open");
  await evaluate('document.querySelector("#format").value='+JSON.stringify(format));
  await click("#paste");
  await call("Input.insertText",{text:s});
  await click("#load");
 };
 await textcheck("潜在重复风险");
 await click(".receipt");
 await textcheck("检查点 L7");await textcheck("复核通过");
 await click('[data-demo="reconciled"]');await ready();await textcheck("检查点 L5");
 await textcheck("复核通过");await textcheck("当时未决 · charge");
 await click("#scrub");
 await ready();
 await click('[data-demo="codex"]');await ready();await textcheck("lab:2");await textcheck("仍有未决");
 assert.doesNotMatch(await body(),/SYNTHETIC_|synthetic-command/);
 await click(".session");await ready();await textcheck("检查点 L3");await textcheck("文件中还有其他会话");
 await click('[data-demo="damaged"]');await ready();await textcheck("重复投递，已去重");await textcheck("缺失序号 · 3");
 await loadFile(resolve("examples/disconnect.jsonl"));await ready();await textcheck("当时未决 · charge");
 await click(".session:last-of-type");await ready();await textcheck("复核通过");
 await loadFile(resolve("examples/codex-retry.jsonl"),"codex");await ready();await textcheck("流错误");
 assert.doesNotMatch(await body(),/SYNTHETIC_|synthetic-command/);
 await paste('{"session":"q","seq":1,"type":"start"}\n{"session":"q","seq":2,"type":"finish"}');
 await ready();await textcheck("复核通过");
 await paste('{"session":"q","seq":1,"type":"start"}\n{"session":"q","seq":2,"type":"call","id":"zz"}\n{"session":"q","seq":3,"type":"ok","id":"zz"}\n{"session":"q","seq":4,"type":"finish"}\n{"session":"q","seq":3,"type":"error","id":"zz"}');
 await ready();await textcheck("conflict");
 await evaluate('document.querySelector("#line").value=3;document.querySelector("#line").dispatchEvent(new Event("change"))');
 await ready();await textcheck("撤回 1");
 await paste('{"type":"<img src=x onerror=alert(1)>","id":"SYNTHETIC_SECRET"}');
 await textcheck("bad_envelope");assert.doesNotMatch(await body(),/SYNTHETIC_SECRET|onerror/);
 await paste('{"type":');await textcheck("incomplete_json");
 await loadFile(tempfile("invalid.jsonl",Buffer.from([255,254])));await textcheck("文件不是有效的 UTF-8");
 await loadFile(tempfile("huge.jsonl",Buffer.alloc(2097153)));await textcheck("超过 2 MiB");
 await paste(" ");await textcheck("没有可分析");
 await loadFile(tempfile("many.jsonl","{}\n".repeat(10001)));await textcheck("超过 10,000");
 const big=Array.from({length:10000},(_,n)=>JSON.stringify({
  session:"load",seq:n+1,type:n===0?"start":n===9999?"finish":n%2?"call":"ok",
  id:n&&n<9999?"c"+Math.ceil(n/2):undefined})).join("\n");
 const t=Date.now();await loadFile(tempfile("load.jsonl",big));await ready();
 await textcheck("4999");assert.ok(await evaluate("document.querySelectorAll('*').length<450"));
 console.log("10000 lines to rendered UI with picker + waits (ms)",Date.now()-t);
 await click("#timeline .pager button:last-child");await textcheck("2 / 1000");
 await click("#findCall");await call("Input.insertText",{text:"c4999"});
 await textcheck("c4999");
 assert.equal(await evaluate('document.querySelectorAll(".bar").length'),1);
 await click("#pendingOnly");await textcheck("当前筛选没有匹配项");
 await paste(Array.from({length:12},(_,i)=>JSON.stringify({session:"batch"+i,type:"start",seq:1})).join("\n"));
 await ready();await click("#findSession");await call("Input.insertText",{text:"batch11"});
 await click(".session");await ready();
 assert.equal(await evaluate('document.querySelector("h1").textContent'),"batch11");
 const warning=JSON.stringify({type:"item.completed",item:{type:"error",severity:"warning",id:"info",message:"SYNTHETIC_SECRET"}});
 await paste(['{"type":"thread.started","thread_id":"trial"}',warning,'{"type":"turn.started"}','{"type":"turn.completed"}'].join("\n"),"codex");
 await ready();await textcheck("首轮前有全局告警");assert.doesNotMatch(await body(),/SYNTHETIC_SECRET/);
 await click("#reset");await textcheck("选择合成案例");
 assert.equal(await evaluate("document.querySelector('#paste').value.length+document.querySelectorAll('.lane,.event').length"),0);
 await click("#licenses");await textcheck("Apache License");await click("#legal [data-close]");
 console.log("passed: samples, source jumps, checkpoint, thread selectors, file/paste, privacy, late conflict, invalid bytes, size, line limit, paging, reset, licenses");
}
