const assert = require("assert"), vm = require("vm"), fs = require("fs"), path = require("path");
const code = fs.readFileSync(path.join(__dirname,"../plugin/main.js"), "utf8");
const token = "53b43a3f-55ae-4ae3-8df4-92c10f9990b0";
const ids = ["b533d2e2-0cec-4945-8060-d85d3b971bd3","a533d2e2-0cec-4945-8060-d85d3b971bd3","c533d2e2-0cec-4945-8060-d85d3b971bd3","d533d2e2-0cec-4945-8060-d85d3b971bd3","e533d2e2-0cec-4945-8060-d85d3b971bd3"];
const files = new Map([["bridge.json", JSON.stringify({protocol:1,token})], ["request.json","{}"]]);
const file = name => ({async read(){assert(!inModal, "no file reads in modal");if(!files.has(name)) throw Error("missing");return files.get(name)},async write(value){assert(!inModal, "no file writes in modal");files.set(name,value)},async delete(){files.delete(name)}});
const dir = { name:"bridge-v1", isFolder:true, async getEntry(name){if(!files.has(name)) throw Error("missing");return file(name)}, async createFile(name){return file(name)} };
let pixelCalls=0, disposed=0, failRead=false, alerts=0, registered, onGetPixels=null, inModal=false, rejectModal=false, modalCalls=0, delayModal=false;
const doc = {id:5,path:"/local/art.psd",width:2000,height:2667};
const app = {documents:[doc],activeDocument:doc};
const imaging = {async getPixels(opts){
  assert(inModal, "getPixels requires modal scope");pixelCalls++;assert.equal(opts.documentID,5);assert.equal(opts.targetSize.height,1600);
  assert.equal(opts.applyAlpha,true); if(failRead)throw Error("host busy");
  if(onGetPixels) await onGetPixels();
  return {level:0,sourceBounds:{left:0,top:0,right:2000,bottom:2667},imageData:{
    width:1200,height:1600,components:3,componentSize:8,
    async getData(){assert(inModal);return new Uint8Array(1200*1600*3)},dispose(){assert(inModal);disposed++}
  }};
}};
const sandbox={require(name){
  if(name==="photoshop")return {app,imaging,core:{async showAlert(){alerts++},async executeAsModal(fn,options){assert(!inModal);assert(options.interactive);assert.equal(options.timeOut,0.1);modalCalls++;if(rejectModal)throw Error("Host modal");inModal=true;try{if(delayModal) await new Promise(r=>setTimeout(r,120)); await fn({isCancelled:false})}finally{inModal=false}}}};
  if(name==="uxp")return {entrypoints:{setup(def){registered=def}},storage:{localFileSystem:{},formats:{binary:"binary"}}};
  throw Error("Unexpected module");
},console,Date,setInterval:()=>1,clearInterval:()=>{},localStorage:{getItem(){return null}},testDir:dir,config:{protocol:1,token}};
vm.createContext(sandbox);
vm.runInContext(code+'\n;globalThis.test = {geometry,alive,capture,poll,checkFolder,setup(){folder=testDir;marker=config;lastHeartbeat=0;}};',sandbox);
const t=sandbox.test;
function put(id,overrides={}){const req={protocol:1,token,id,expires:Date.now()+11000,expected:"/local/art.psd",maxEdge:1600,...overrides};files.set("request.json",JSON.stringify(req));return req}
function reply(id){return JSON.parse(files.get("reply-"+id+".json"))}
(async()=>{
  assert(registered.commands.connect && registered.commands.status);
  await t.checkFolder(dir);
  t.setup();
  await t.poll();assert.equal(pixelCalls,0);assert(files.has("ready.json"));
  put(ids[0]);await t.poll();let res=reply(ids[0]);
  assert.equal(res.kind,"OK");assert.equal(res.width,1200);assert.equal(res.height,1600);
  assert.equal(files.get("pixels-"+ids[0]+".rgb").byteLength,1200*1600*3);
  assert.equal(disposed,1);assert.equal(alerts,0);
  await t.poll();assert.equal(pixelCalls,1); // no duplicate request
  put(ids[1],{expected:"/local/other.psd"});await t.poll();assert.equal(reply(ids[1]).message,"OTHER_DOCUMENT");assert.equal(pixelCalls,1);
  put(ids[2],{expires:Date.now()-1});await t.poll();assert(!files.has("reply-"+ids[2]+".json"));
  put(ids[2],{token:"other"});await t.poll();assert(!files.has("reply-"+ids[2]+".json"));
  failRead=true;put(ids[2]);await t.poll();assert.equal(reply(ids[2]).message,"PIXELS_UNAVAILABLE");
  failRead=false;
  onGetPixels=()=>{files.set("request.json","{}")};put(ids[3]);await t.poll();
  assert(!files.has("reply-"+ids[3]+".json"));assert(!files.has("pixels-"+ids[3]+".rgb"));assert.equal(disposed,2);
  onGetPixels=null;
  put(ids[4]);await t.poll();assert.equal(reply(ids[4]).kind,"OK");
  const cropped=t.geometry(4000,2000,1600,{left:100,top:50,right:1800,bottom:900},1);
  assert.equal(cropped.width,1600);assert.equal(cropped.height,800);assert.equal(cropped.left,80);
  assert.equal(cropped.top,40);assert.equal(cropped.right,1440);assert.equal(cropped.bottom,720);
  assert(!inModal);
  const oldCalls=modalCalls, oldPixels=pixelCalls;
  const late=await t.capture(put("1533d2e2-0cec-4945-8060-d85d3b971bd3",{startBy:Date.now()-1}),async()=>true);
  assert.equal(late.message,"CANCELLED");assert.equal(modalCalls,oldCalls);
  delayModal=true;
  const delayed=await t.capture(put("2533d2e2-0cec-4945-8060-d85d3b971bd3",{startBy:Date.now()+900}),async()=>true);
  assert.equal(delayed.message,"CANCELLED");assert.equal(pixelCalls,oldPixels);
  delayModal=false;
  rejectModal=true;
  const n=pixelCalls;const busy=await t.capture(put("f533d2e2-0cec-4945-8060-d85d3b971bd3"),async()=>true);
  assert.equal(busy.message,"PIXELS_UNAVAILABLE");assert.equal(pixelCalls,n);assert(!inModal);
  assert(busy.detail.includes("enter pixel scope"));assert(modalCalls>0);
  console.log("PASS: modal scope, no filesystem I/O in scope, expired quiet window, delayed modal, rejected modal, local handshake, read-only pixel route, background poll, dimensions, crop padding geometry, wrong document, request deduplication, expiry, cancellation, busy host, release of image data.");
})().catch(e=>{console.error(e);process.exit(1)});
