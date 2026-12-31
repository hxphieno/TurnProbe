"use strict";
const $ = id => document.getElementById(id);
const samples = JSON.parse($("fixtures").textContent);
// A classic Blob worker works on file: pages without a cross-origin module fetch.
const workerURL = URL.createObjectURL(new Blob([
  "const {dispatch}=(()=>{const exports={};\n",
  Uint8Array.from(atob($("engine").textContent),ch=>ch.charCodeAt(0)),
  "\nreturn exports;})();\n", $("worker").textContent
], {type:"text/javascript"}));
let worker, desk, index, session, track, lines, at, entries, source, demo;
let needle, onlyPending, seq = 0, timer, lanePage, eventPage, tab, sessionPage, changePage, comparison;
const phase = {new:"尚未开始", active:"进行中", failed:"已中断", finished:"已结束"};
const names = {start:"开始", call:"调用", ok:"成功回执", error:"失败回执", fail:"中断", resume:"恢复",
  finish:"结束", item_warning:"轮内告警", item_error:"错误通知", thread_error:"流错误",
  pending:"未决", absent:"尚未调用", withdrawn:"证据撤回"};
const problems = {size:"输入超过 2 MiB。请用 CLI 检查更大的文件。", encoding:"文件不是有效的 UTF-8。",
  empty:"没有可分析的记录。", lines:"超过 10,000 行。请改用 CLI。",
  analysis:"无法完成本次分析。请核对文件、浏览器和输入格式。"};
const tips = {
  pre_turn_warning:"首轮前告警，请查原始通知是否丢事件", duplicate:"重复投递，已去重",
  jump:"序号跳跃", late:"迟到的序号", conflict:"同序号冲突，先前证据已撤回",
  bad_envelope:"检查信封字段、序号和所选格式", missing_thread:"需要 thread.started",
  outside_turn:"事件不在有效轮次内", session_not_found:"检查点尚未包含选中会话",
  incomplete_json:"JSON 不完整，检查截断", bad_json_object:"需要有效的 JSON 对象",
  duplicate_key:"对象含重复键", unresolved_calls:"还有未核对的调用", no_turn:"没有有效轮次",
  item_identity_changed:"调用身份发生变化", thread_mismatch:"线程不匹配"
};
function el(tag, cls, ...children) {
  const n = document.createElement(tag);
  if (cls) n.className = cls;
  n.append(...children);
  return n;
}
const box = (cls,...kids) => el("div",cls,...kids);
const tag = (text,cls="") => el("span",cls,String(text));
function btn(label, fn, cls="") {
  const b = el("button",cls,label);
  b.onclick = fn;
  return b;
}
const pill = (label, cls="") => tag(label,"pill "+cls);
function pager(count, page, size, set) {
  const pages = Math.ceil(count/size);
  if (pages<2) return "";
  const prev = btn("‹",()=>set(page-1)), next = btn("›",()=>set(page+1));
  prev.disabled = !page;
  next.disabled = page>=pages-1;
  prev.ariaLabel="上一页"; next.ariaLabel="下一页";
  return box("row pager",prev,tag((page+1)+" / "+pages),next);
}
function clear() {
  clearTimeout(timer);
  worker?.terminate();
  ++seq;
  desk=session=track=entries=comparison=worker=null;
  needle=""; onlyPending=false;
  $("workspace").hidden=true;
  for (const id of ["sessions","heading","timeline","comparison","evidence","changes"]) $(id).replaceChildren();
  for (const b of document.querySelectorAll("[data-demo]")) b.setAttribute("aria-pressed","false");
  $("file").value=$("paste").value="";
  $("status").textContent="选择合成案例，或导入已脱敏的 JSONL。";
}
function problem(code) {
  clear();
  $("status").textContent=problems[code] || problems.analysis;
}
function load(data, name="") {
  clear();
  demo=name;
  source=data.codex?"Codex exec":"TurnProbe";
  $("status").textContent="正在本地分析…";
  for (const b of document.querySelectorAll("[data-demo]")) b.setAttribute("aria-pressed",String(b.dataset.demo===name));
  try {
    const w = worker = new Worker(workerURL);
    w.onerror=()=>{ if (w===worker) problem("analysis"); };
    w.onmessage=({data:r})=>{
      if (w!==worker || r.seq!==seq) return;
      if (r.problem) return problem(r.problem);
      if (r.desk) {
        desk=r.desk; lines=r.lines;
        $("status").textContent="";
        const list=desk.report.sessions;
        if (!list.length) {
          const issues=desk.report.issues;
          $("status").replaceChildren(el("h3","","未识别到可复核的会话"),
            tag("请检查格式和首条记录。共 "+issues.length+" 项诊断。"),
            ...issues.slice(0,10).map(i=>box("notice","L"+i.line+" · "+i.code+"  "+(tips[i.code]||""))));
          w.terminate(); return;
        }
        $("workspace").hidden=false;
        selectSession(name==="codex"?1:0);
      } else {
        comparison=r.diff;
        showComparison();
      }
    };
    w.postMessage({...data,load:true,seq});
  } catch { problem("analysis"); }
}
function listSessions() {
  const list=desk.report.sessions;
  const offset=sessionPage*8;
  const region=$("sessions");
  if (!region.childElementCount) {
    region.append(el("h2","",source==="Codex exec"?"轮次":"会话",tag(list.length,"count")));
    if (list.length>8) {
      const search=el("input","search");
      search.type="search";search.placeholder="筛选会话或轮次";search.ariaLabel=search.placeholder;
      search.id="findSession";search.autocomplete="off";search.spellcheck=false;
      search.oninput=()=>{ sessionPage=0;listSessions(); };
      region.append(search);
    }
    const buttons=box("sessionList");buttons.id="sessionList";region.append(buttons);
  }
  const query=$("findSession")?.value.trim()||"";
  const matches=list.map((s,i)=>i).filter(i=>list[i].session.includes(query));
  $("sessionList").replaceChildren(...matches.slice(offset,offset+8).map(i=>{
      const s=list[i];
      const b=btn(s.session,()=>selectSession(i),"session");
      b.title=s.session; b.setAttribute("aria-pressed",String(index===i));
      b.prepend(tag("",s.action==="done"&&!s.findings.length?"dot green":"dot orange"));
      return b;
    }),matches.length?"":tag("无匹配会话","small"),pager(matches.length,sessionPage,8,p=>{sessionPage=p;listSessions();}));
}
function selectSession(i) {
  if ($("findSession")) $("findSession").value="";
  needle=""; onlyPending=false;
  index=i; sessionPage=Math.floor(i/8);
  session=desk.report.sessions[i]; track=desk.tracks[i];
  listSessions();
  entries=[...session.steps,...session.findings,...desk.report.issues].sort((a,b)=>a.line-b.line);
  tab=entries.some(e=>e.code)?"issues":"all";
  lanePage=eventPage=0;
  const title=box("title",el("h1","",session.session),pill(phase[session.phase]||session.phase));
  const counts=box("metrics",...[[session.calls,"调用"],[track.peak,"并发峰值"],[session.pending.length,"最终未决"]]
    .map(([n,t])=>box("",el("strong","",String(n)),tag(t))));
  $("heading").replaceChildren(box("",tag((demo?"合成案例":"本地导入")+"   /   "+source+"   /   "+lines+" 行","eyebrow"),title),counts);
  at=track.focus;
  renderTimeline();
  changeLine(track.focus, true);
}
function jump(line) { return line?btn("L"+line,()=>changeLine(line,true),"link mono"):tag("—"); }
function renderTimeline() {
  const spans=track.spans;
  const slider=el("input","scrub");
  slider.type="range"; slider.min=1; slider.max=lines; slider.id="scrub";
  slider.ariaLabel="断流检查点行号"; slider.oninput=()=>changeLine(+slider.value,true);
  const input=el("input","line");
  input.type="number";input.min=1;input.max=lines;input.id="line";input.ariaLabel="跳到物理行";
  input.onchange=()=>changeLine(+input.value,true);
  const controls=box("row",btn("−",()=>changeLine(at-1,true)),input,btn("＋",()=>changeLine(at+1,true)));
  const tl=$("timeline");
  tl.replaceChildren(box("between",el("h3","","调用时间线"),pill("按物理行","blue")),
    box("between scrubrow",tag("检查点","muted"),slider,controls));
  if (spans.length>5) {
    const search=el("input","search");
    search.type="search";search.placeholder="筛选调用 ID";search.ariaLabel=search.placeholder;
    search.id="findCall";search.spellcheck=false;search.autocomplete="off";
    search.oninput=()=>{needle=search.value.trim();lanePage=0;renderPlot();};
    const pending=btn("仅未决 "+session.pending.length,()=>{
      onlyPending=!onlyPending; lanePage=0;
      pending.setAttribute("aria-pressed", String(onlyPending)); renderPlot();
    });
    pending.id="pendingOnly";pending.setAttribute("aria-pressed","false");
    tl.append(box("row filter",search,pending));
  }
  const graph=box("");graph.id="graph";tl.append(graph);
  renderPlot();
}
function renderPlot() {
  const spans=track.spans.filter(s=>(!onlyPending || s.outcome==="pending") && s.id.includes(needle));
  const plot=box("plot");
  const ticks=box("axis");
  const pos=n=>lines===1?50:100*(n-1)/(lines-1);
  const count=lines<=9 ? lines : 5;
  for (let n=0;n<count;n++) {
    const line=Math.round(1+n*(lines-1)/Math.max(1,count-1));
    const tick=btn("L"+line,()=>changeLine(line,true),"tick");
    tick.dataset.line=line;tick.style.left=pos(line)+"%";ticks.append(tick);
  }
  plot.append(box("lane",tag("调用 ID","eyebrow"),ticks,tag("回执","eyebrow")));
  for (const s of spans.slice(lanePage*5,lanePage*5+5)) {
    const start=pos(s.start), stop=pos(s.stop||lines);
    const path=box("path");
    const bar=btn("",()=>changeLine(s.start,true),"bar "+s.outcome);
    bar.title=bar.ariaLabel=s.id+" · L"+s.start+" → "+(s.stop?"L"+s.stop:"未决");
    bar.style.left=start+"%";bar.style.width=(stop-start)+"%";
    const marker=tag("","cursor");
    path.append(bar,marker);
    const label=btn(s.id,()=>changeLine(s.start,true),"callid");
    label.title=s.id+" · L"+s.start;
    const receipt=s.stop?btn((s.outcome==="ok"?"✓ ":"× ")+"L"+s.stop,()=>changeLine(s.stop,true),"receipt "+s.outcome):pill("未决","amber");
    plot.append(box("lane",label,path,receipt));
  }
  if (!spans.length) plot.append(box("empty",track.spans.length?"当前筛选没有匹配项。":"当前可信前缀中没有调用。"));
  $("graph").replaceChildren(plot,box("between",tag("横条为调用至回执，点击行号移动蓝色检查点。","small"),
    pager(spans.length,lanePage,5,p=>{lanePage=p;renderPlot();})));
  syncLine();
}
function syncLine() {
  $("line").value=$("scrub").value=at;
  for (const tick of document.querySelectorAll(".tick")) tick.classList.toggle("point",+tick.dataset.line===at);
  for (const m of document.querySelectorAll(".cursor")) m.style.left=(lines===1?50:100*(at-1)/(lines-1))+"%";
}
function changeLine(line, locate=false) {
  at=Math.max(1,Math.min(lines,Math.round(line)||1));
  syncLine();
  if (locate) {
    if (!entries.some(e=>e.code&&e.line===at)) tab="all";
    const rows=filtered();
    const idx=rows.findIndex(e=>e.line>=at);
    eventPage=Math.floor(Math.max(0,idx<0?rows.length-1:idx)/6);
  }
  showEvidence();
  $("comparison").replaceChildren(el("h3","","正在比较 L"+at+" …"));
  $("changes").replaceChildren();
  changePage=0;
  clearTimeout(timer);
  const request=++seq;
  timer=setTimeout(()=>worker.postMessage({seq:request,key:session.session,at}),75);
}
function filtered() { return tab==="issues"?entries.filter(e=>e.code):entries; }
function showEvidence() {
  const panel=$("evidence"), rows=filtered();
  const n=session.findings.length+desk.report.issues.length;
  const filters=box("row tabs");
  for (const [key,label] of [["all","全部 "+entries.length],["issues","诊断 "+n]]) {
    filters.append(btn(label,()=>{tab=key;eventPage=0;showEvidence();},key===tab?"on":""));
  }
  panel.replaceChildren(box("between",el("h3","","源行证据"),filters));
  const current=entries.filter(e=>e.line===at);
  const detail=current.map(e=>e.code?(tips[e.code]||e.code):((names[e.kind]||e.kind)+" "+(e.id||"")));
  panel.append(box("notice","L"+at+" · "+(detail.join(" / ")||"该行无当前会话的已采信步骤或诊断")));
  for (const e of rows.slice(eventPage*6,eventPage*6+6)) {
    const note=e.code ? (tips[e.code]||"请核对原始记录") : (e.id||"—");
    const info=box("event"+(e.line===at?" chosen":""),
      jump(e.line),tag(e.code||names[e.kind]||e.kind,e.code?"fault":""),
      tag(note,"mono"),e.related_line?jump(e.related_line):tag(e.code?"":"未决 "+e.outstanding,"small"));
    panel.append(info);
  }
  if (!rows.length) panel.append(box("empty","没有诊断。"));
  panel.append(box("between",tag("仅展示采信步骤与诊断，不显示原始载荷。","small"),
    pager(rows.length,eventPage,6,p=>{eventPage=p;showEvidence();})));
}
function showComparison() {
  const {review:r,overlap}=comparison;
  const before=r.before.sessions[0], after=r.after.sessions[0];
  const snapshot=(s,title)=>box("snapshot",tag(title,"eyebrow"),
    el("strong","",s?(phase[s.phase]||s.phase):"无会话"),
    tag(s?s.pending.length+" 未决 · "+s.succeeded+" 成功":"无可信快照","small"));
  const panel=$("comparison");
  const note={
    clear:"所选检查点后的复核通过。仍需独立确认业务结果。",
    withdrawn:"后续记录使先前证据失效，请检查冲突行。",
    overlap:"旧调用未决时又发起了新调用。请查幂等记录，日志无法证明重复执行。",
    repair:"只采信无歧义的前缀。请先核对源行诊断和缺失记录。",
    pending:"仍有未决调用。先核对服务端回执，再决定是否重试。",
    warning:"首轮前有全局告警。请核查源日志是否丢失事件。",
    added:"检查点之后出现新调用，请确认是否符合预期。",
    failed_receipt:"存在失败回执，请核对对应调用。",
    interrupted:"会话未闭合，请核对是否缺少后续事件。",
    inspect:"按诊断与源行核对原始记录。"
  }[comparison.reason];
  const badge=r.clear?"复核通过":overlap?"潜在重复风险":"需要复核";
  panel.replaceChildren(box("between",el("h3","","断流对照"),pill(badge,r.clear?"mint":"amber")),
    box("snapshots",snapshot(before,"检查点 L"+at),tag("→"),snapshot(after,"最终 EOF")),
    box("advice "+(r.clear?"mint":"amber"),note));
  if (before?.pending.length) panel.append(box("notice","当时未决 · "+before.pending.slice(0,3).join("、")+(before.pending.length>3?" …":"")));
  if (after?.gaps.length) panel.append(box("notice","缺失序号 · "+after.gaps.slice(0,4).map(g=>g.first===g.last?g.first:g.first+"–"+g.last).join("、")+(after.gaps.length>4?" …":"")));
  if (desk.report.issues.length) panel.append(box("notice","全局诊断 "+desk.report.issues.length+" 项 · "+desk.report.issues[0].code));
  if (!desk.report.clean && r.clear) panel.append(box("notice","当前会话已通过，文件中还有其他会话需要复核。"));
  showChanges();
}
function showChanges() {
  const {review:r,added,withdrawn}=comparison;
  const panel=$("changes");
  panel.replaceChildren(box("between",el("h3","","调用变化"),pill(r.changes.length+" 项")));
  panel.append(box("notice","新增 "+added+"  ·  撤回 "+withdrawn+"  ·  最终失败回执 "+session.errors));
  for (const c of r.changes.slice(changePage*4,changePage*4+4)) {
    const from=box("row",tag(names[c.previous]),c.previous_result_line?jump(c.previous_result_line):"");
    const to=box("row",tag(names[c.current]),c.result_line?jump(c.result_line):"");
    panel.append(box("change",box("between",el("strong","mono",c.id),jump(c.call_line)),box("between",from,tag("→"),to)));
  }
  if (!r.changes.length) panel.append(box("empty","没有待核对的调用变化。请同时查看复核结论与诊断。"));
  panel.append(pager(r.changes.length,changePage,4,p=>{changePage=p;showChanges();}));
}
for (const b of document.querySelectorAll("[data-demo]")) {
  const name=b.dataset.demo;
  b.onclick=()=>load({text:samples[name],codex:name==="codex"},name);
}
$("open").onclick=()=>$("importer").showModal();
$("licenses").onclick=()=>$("legal").showModal();
for(const b of document.querySelectorAll("[data-close]")) b.onclick=()=>b.closest("dialog").close();
$("importer").onclose=()=>{ $("file").value=$("paste").value=""; };
$("file").onchange=()=>{ if ($("file").files.length) $("paste").value=""; };
$("paste").oninput=()=>{ if ($("paste").value) $("file").value=""; };
$("load").onclick=()=>{
  const data={file:$("file").files[0],text:$("paste").value,codex:$("format").value==="codex"};
  $("importer").close();
  load(data);
};
$("reset").onclick=clear;
$("licenses").title="本地查看 MIT、MoonBit core 许可和声明";
window.addEventListener("pagehide", clear);
load({text:samples.retry,codex:false},"retry");
