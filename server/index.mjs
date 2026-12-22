import { createServer } from 'node:http';
import { readFileSync, createReadStream, statSync } from 'node:fs';
import { randomUUID } from 'node:crypto';
import { extname, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import { once } from 'node:events';
import { initializeApp, cert } from 'firebase-admin/app';
import { getAuth } from 'firebase-admin/auth';
import { getFirestore } from 'firebase-admin/firestore';
import { env, check, lm, aws, listLocal, streamLocal, openSecret, seal, reserveTest } from './local.mjs';
import { listBedrock, streamBedrock } from './bedrock.mjs';
import { cloudDefaults, listCloud, streamCloud } from './cloud.mjs';
import { MAX_BODY_BYTES, MAX_IMAGES_PER_CHAT, parseImages } from './images.mjs';

const account=JSON.parse(readFileSync(env.GOOGLE_APPLICATION_CREDENTIALS,'utf8'));
check(account.project_id===env.FIREBASE_PROJECT_ID,'WRONG_PROJECT');
initializeApp({credential:cert(account), projectId:account.project_id});
const db=getFirestore();
const root=fileURLToPath(new URL('../build/web/',import.meta.url));
const types={'.html':'text/html; charset=utf-8','.js':'text/javascript','.mjs':'text/javascript','.css':'text/css','.json':'application/json','.wasm':'application/wasm','.png':'image/png','.svg':'image/svg+xml','.ttf':'font/ttf','.otf':'font/otf','.woff2':'font/woff2'};
const managed=uid=>uid===env.OAKAI_OWNER_UID?[lm,aws,...cloudDefaults].filter(c=>c.token&&c.modelId):[];
const vault=uid=>db.collection('providerSecrets').doc(uid).collection('connections');
function reply(res,code,obj) {
  res.writeHead(code,{'Content-Type':'application/json','Cache-Control':'no-store'});
  res.end(JSON.stringify(obj));
}
function serve(path,res) {
  const file=resolve(root,path==='/'?'index.html':'.'+path);
  const type=types[extname(file)];
  if (!file.startsWith(root)|| !type || file.includes(sep+'.') || !statSync(file,{throwIfNoEntry:false})?.isFile()) return reply(res,404,{error:'NOT_FOUND'});
  res.setHeader('Content-Type',type);
  res.setHeader('Cache-Control','no-cache');
  createReadStream(file).on('error',()=>res.destroy()).pipe(res);
}
function clean(c) {
  return {id:c.id,name:c.name,type:c.type,region:c.region||'',modelId:c.modelId||'',
    allowCrossRegion:!!c.allowCrossRegion,managed:!!c.managed,models:c.models||[]};
}
async function lookup(uid,id) {
  check(typeof id==='string'&&/^[a-z0-9-]{1,64}$/.test(id));
  const local=managed(uid).find(c=>c.id===id);
  if (local) return local;
  check(!id.startsWith('owner-'),'NO_CONNECTION');
  const data=(await vault(uid).doc(id).get()).data();
  check(data,'NO_CONNECTION');
  return {...data,token:openSecret(data.box,uid+'/'+id)};
}
const ownerCache=new Map();
async function describe(config,signal) {
  const list=config.type==='lmstudio'?listLocal:config.type==='bedrock'?listBedrock:listCloud;
  let models = await list(config,signal);
  if(config.managed && config.type==='bedrock') models=models.filter(m=>m.id===config.modelId);
  const distinct=new Map();
  for(const m of models) {
    const available=m.available!==false && m.streaming!==false && (!m.crossRegion||config.allowCrossRegion);
    distinct.set(m.id,{id:m.id,name:m.name||m.id,crossRegion:!!m.crossRegion,available,
      enabled:available && (config.modelId? m.id===config.modelId : m.enabled!==false)});
  }
  check(distinct.size>0,'NO_MODELS');
  if(config.modelId)check(distinct.has(config.modelId),'MODEL_MISSING');
  const result=clean({...config,models:[...distinct.values()]});
  if(config.managed)ownerCache.set(config.id,result);
  return result;
}
async function readBody(req,limit=320000) {
  check(req.headers['content-type']?.startsWith('application/json'));
  const chunks=[];let size=0;
  for await(const chunk of req){size+=chunk.length;check(size<=limit,'TOO_LARGE');chunks.push(chunk)}
  const data=JSON.parse(Buffer.concat(chunks).toString('utf8'));
  check(data && typeof data==='object' && !Array.isArray(data));return data;
}
const activeChats=new Set();
async function chat(uid,body,signal,res) {
  const {connectionId,model,messages,instructions=''}=body;
  check(!activeChats.has(uid),'BUSY');
  activeChats.add(uid);
  try {
    const c=await lookup(uid,connectionId);
    check(typeof model==='string'&&model.length>0 && model.length<=256 && typeof instructions==='string'&&instructions.length<=34000);
    check(Array.isArray(messages)&&messages.length>=1&&messages.length<=80&&messages.at(-1)?.role==='user');
    let imageCount=0;
    const items=messages.map(m=>{
      check(['user','assistant'].includes(m.role)&&typeof m.content==='string'&&m.content.trim().length>0);
      check(m.role==='user'||m.images==null);
      const images=parseImages(m.images);
      imageCount+=images.length;
      return images.length?{role:m.role,content:m.content,images}:{role:m.role,content:m.content};
    });
    check(imageCount<=MAX_IMAGES_PER_CHAT,'BAD_IMAGE');
    const metadata = c.managed ? ownerCache.get(c.id) || await describe(c,signal) : c;
    check(metadata.models.some(m=>m.id===model&&m.available),'MODEL_MISSING');
    const input={messages:items,instructions,model,signal,maxTokens:1024};
    if(c.type==='bedrock'&&c.managed)reserveTest(c,input);
    const stream=(c.type==='lmstudio'?streamLocal:c.type==='bedrock'?streamBedrock:streamCloud)(c,input);
    res.writeHead(200,{'Content-Type':'application/x-ndjson','Cache-Control':'no-store','X-Accel-Buffering':'no'});
    res.flushHeaders();
    let count=0;
    try {
      for await (const delta of stream) {
        if(signal.aborted)return;
        if(!delta)continue;
        count+=delta.length;
        if(!res.write(JSON.stringify({delta})+'\n'))await once(res,'drain',{signal});
      }
    } catch(e) {
      // Providers reject image input for text-only models with a generic
      // bad-request; name the actual remedy instead.
      if(imageCount>0&&count===0&&['BAD_REQUEST','BEDROCK_INPUT'].includes(e.code))check(false,'NO_VISION');
      throw e;
    }
    check(count>0,'NO_TEXT');
    res.end('{"done":true}\n');
  } finally {activeChats.delete(uid)}
}
async function api(req,res,path,signal) {
  const token=req.headers.authorization?.match(/^Bearer (.+)$/)?.[1];
  check(token,'AUTH');
  const verified=await getAuth().verifyIdToken(token,true).catch(()=>null);
  check(verified?.uid,'AUTH');
  const uid=verified.uid;
  if(path==='/api/connections'&&req.method==='GET') {
    const [snap,local]=await Promise.all([
      vault(uid).get(),Promise.all(managed(uid).map(async c=>{
        try{return ownerCache.get(c.id)||await describe(c,AbortSignal.any([signal,AbortSignal.timeout(12000)]))}
        catch{return clean(c)}
      }))]);
    return reply(res,200,{connections:[...local,...snap.docs.map(d=>clean(d.data()))]});
  }
  check(req.method==='POST','NOT_FOUND');
  const data=await readBody(req,path==='/api/chat'?MAX_BODY_BYTES:320000);
  if(path==='/api/chat')return chat(uid,data,signal,res);
  if(path==='/api/refresh') {
    const config=await lookup(uid,data.id);
    const result=await describe(config,signal);
    if(!config.managed)await vault(uid).doc(config.id).update({models:result.models});
    return reply(res,200,result);
  }
  if(path==='/api/remove') {
    check(typeof data.id==='string'&&/^[a-f0-9-]{36}$/.test(data.id));
    await vault(uid).doc(data.id).delete();return reply(res,200,{ok:true});
  }
  if(path==='/api/connect') {
    const {name,region='',modelId,allowCrossRegion,type}=data;
    check(['bedrock','openai','anthropic','gemini'].includes(type));
    check(typeof name==='string'&&name.trim().length>0&&name.length<=80);
    check(type!=='bedrock'||typeof region==='string'&&/^(us|eu|ap|ca|sa|me|af|il|mx)-[a-z]+-\d+$/.test(region),'BEDROCK_CONFIG');
    check(typeof modelId==='string'&&modelId.length<=256);
    let id=randomUUID(), token=data.token;
    if(data.id){
      const previous=await lookup(uid,data.id); check(!previous.managed && previous.type===type);
      id=previous.id;
      if(!token && previous.region===region)token=previous.token;
    }
    check(typeof token==='string' && /^[!-~]{12,16000}$/.test(token),'BAD_KEY');
    const config={id,name,type,region,modelId,allowCrossRegion:allowCrossRegion===true,token};
    const meta=await describe(config,signal);
    await vault(uid).doc(id).set({...meta,box:seal(token,uid+'/'+id)});
    return reply(res,200,meta);
  }
  reply(res,404,{error:'NOT_FOUND'});
}
const server=createServer(async(req,res)=>{
  const interrupt=new AbortController();
  res.on('close',()=>interrupt.abort());
  const signal=AbortSignal.any([interrupt.signal,AbortSignal.timeout(180000)]);
  try {
    check(['localhost:7357','127.0.0.1:7357'].includes(req.headers.host),'HOST');
    if(req.headers.origin)check(['http://localhost:7357','http://127.0.0.1:7357'].includes(req.headers.origin),'HOST');
    const path=new URL(req.url,'http://localhost:7357').pathname;
    res.setHeader('X-Content-Type-Options','nosniff');
    res.setHeader('Referrer-Policy','no-referrer');
    res.setHeader('X-Frame-Options','DENY');
    if(path.startsWith('/api/'))return await api(req,res,path,signal);
    if(req.method==='GET'||req.method==='HEAD')return serve(path,res);
    reply(res,405,{error:'METHOD'});
  } catch(e) {
    if(res.destroyed||res.writableEnded)return;
    const error=/^[A-Z_]{2,35}$/.test(e.code)?e.code:'UNAVAILABLE';
    if(res.headersSent)res.end(JSON.stringify({error})+'\n');
    else reply(res,error==='AUTH'?401:error==='NO_CONNECTION'||error==='HOST'?403:400,{error});
  }
});
server.listen(7357,'127.0.0.1',()=>console.log('Oakai is available at http://localhost:7357'));
