// The Oakai gateway, shared by the development server and Firebase.
import { randomUUID } from 'node:crypto';
import { once } from 'node:events';
import { getAuth } from 'firebase-admin/auth';
import { getFunctions } from 'firebase-admin/functions';
import { hosted } from './settings.mjs';
import { db } from './firebase.mjs';
import { env, check, lm, aws, listLocal, streamLocal, openSecret, seal, checkApproved, reserveCloud, settleCloud, usesOwnerKey } from './local.mjs';
import { listBedrock, streamBedrock, generateBedrockImage } from './bedrock.mjs';
import { cloudDefaults, listCloud, streamCloud, generateImage, synthesizeSpeech, createLiveSession, cloudHeaders } from './cloud.mjs';
import { LIVE_MODEL, LIVE_RESERVE, LIVE_SECONDS, liveRequest, readLiveSession, superviseLive } from './live.mjs';
import { OVERRIDE_KINDS, mergeOverrides } from './overrides.mjs';
import { chatCost, chatReserve } from './spend.mjs';
import { knownMaxOutput, pickTools } from './catalog.mjs';
import { SHAPES, MAX_SPEECH_CHARS } from './media.mjs';
import { MAX_BODY_BYTES, MAX_IMAGES_PER_CHAT, parseImages } from './images.mjs';

// LM Studio runs on the owner's own network, which hosted code cannot reach; the
// app connects to it directly instead.
const managed=uid=>uid===env.OAKAI_OWNER_UID?[...(hosted?[]:[lm]),aws,...cloudDefaults].filter(c=>c.token&&c.modelId):[];
const vault=uid=>db.collection('providerSecrets').doc(uid).collection('connections');
export function reply(res,code,obj) {
  res.writeHead(code,{'Content-Type':'application/json','Cache-Control':'no-store'});
  res.end(JSON.stringify(obj));
}
function clean(c) {
  return {id:c.id,name:c.name,type:c.type,region:c.region||'',modelId:c.modelId||'',
    allowCrossRegion:!!c.allowCrossRegion,managed:!!c.managed,
    // Connections saved before reply limits existed don't list a maximum.
    models:(c.models||[]).map(m=>{const max=m.maxOutput??knownMaxOutput(c.type,m.id);return max?{...m,maxOutput:max}:m}),tools:c.tools||{}};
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
  const rows = await list(config,signal);
  // Media tools (image, speech, ...) are chosen from the same catalog; only
  // chat models appear in the model picker.
  const tools = ['openai','gemini','anthropic','bedrock'].includes(config.type) ? pickTools(rows) : {};
  let models = rows.filter(m=>!m.kind||m.kind==='chat');
  if(config.managed && config.type==='bedrock') models=models.filter(m=>m.id===config.modelId);
  const distinct=new Map();
  for(const m of models) {
    const available=m.available!==false && m.streaming!==false && (!m.crossRegion||config.allowCrossRegion);
    distinct.set(m.id,{id:m.id,name:m.name||m.id,crossRegion:!!m.crossRegion,available,
      ...(m.maxOutput?{maxOutput:m.maxOutput}:{}),
      ...(m.vision!=null?{vision:m.vision}:{}),...(m.search?{search:true}:{}),...(m.retiring?{retiring:true}:{}),
      enabled:available && (config.modelId? m.id===config.modelId : m.enabled!==false)});
  }
  check(distinct.size>0,'NO_MODELS');
  if(config.modelId)check(distinct.has(config.modelId),'MODEL_MISSING');
  const result=clean({...config,models:[...distinct.values()],tools});
  if(config.managed)ownerCache.set(config.id,result);
  return result;
}
// Picks the connection and model for a media task. Tools ONLY come from
// the same provider type as the preferred connection (the chat's connection),
// or from an explicit override. No silent fallback to other providers.
async function toolFor(uid,kind,preferId,overrideId,signal){
  const managedList=managed(uid);
  const snap=await vault(uid).get();
  const allConfigs=new Map();
  for(const c of managedList)allConfigs.set(c.id,c);
  for(const d of snap.docs)allConfigs.set(d.id,{...d.data(),id:d.id});

  // If there's an explicit override for this tool kind, use only that connection.
  if(overrideId && allConfigs.has(overrideId)){
    const config=await lookup(uid,overrideId).catch(()=>null);
    if(config&&['openai','gemini','bedrock'].includes(config.type)){
      let meta=config.managed?ownerCache.get(config.id):config;
      if(!meta?.tools){
        meta=await describe(config,signal).catch(()=>null);
        if(meta&&!config.managed)await vault(uid).doc(overrideId).update({models:meta.models,tools:meta.tools});
      }
      if(meta?.tools?.[kind])return {config,model:meta.tools[kind]};
    }
    check(false,'NO_TOOL');
  }

  // Find the preferred connection's type to restrict tool search to same provider.
  const preferredConfig=preferId?await lookup(uid,preferId).catch(()=>null):null;
  const preferredType=preferredConfig?.type;

  // Only look at connections of the SAME provider type as the chat's connection.
  // Anthropic doesn't have image/speech APIs, so they get NO_TOOL.
  const candidates=[...allConfigs.keys()].filter(id=>{
    const c=allConfigs.get(id);
    const type=c.type||(c.box?'vault':null);
    return ['openai','gemini','bedrock'].includes(type)&&(!preferredType||type===preferredType);
  });
  candidates.sort((a,b)=>(b===preferId)-(a===preferId));

  for(const id of candidates){
    const config=await lookup(uid,id).catch(()=>null);
    if(!config||!['openai','gemini','bedrock'].includes(config.type))continue;
    let meta=config.managed?ownerCache.get(config.id):config;
    if(!meta?.tools){
      meta=await describe(config,signal).catch(()=>null);
      if(meta&&!config.managed)await vault(uid).doc(id).update({models:meta.models,tools:meta.tools});
    }
    if(meta?.tools?.[kind])return {config,model:meta.tools[kind]};
  }
  check(false,'NO_TOOL');
}
// Requests a provider rejected before doing any work are not billed.
const REJECTED=['BAD_REQUEST','BAD_KEY','ACCESS','MODEL_MISSING','QUOTA','BEDROCK_INPUT','BEDROCK_ACCESS','BEDROCK_THROTTLED','BEDROCK_MODEL'];
async function unbilledIfRejected(settle,work){
  try{return await work}
  catch(e){if(REJECTED.includes(e.code))await settle(0);throw e}
}
const OPENAI_IMAGE_PRICE={text:5,image:8,output:30}; // micro-USD per token
// Overrides have their own server-written document. They used to share
// settings/ai, which the app replaces whenever a model preference changes.
const settingsDoc=(uid,name)=>db.collection('users').doc(uid).collection('settings').doc(name);
const toolSettings=uid=>settingsDoc(uid,'tools');
async function getToolOverrides(uid){
  const own=await toolSettings(uid).get();
  if(own.exists)return own.data().toolOverrides||{};
  return (await settingsDoc(uid,'ai').get()).data()?.toolOverrides||{};
}
// Creates a GPT-Live WebRTC session for real-time voice.
async function live(uid,body,signal,res){
  const overrides=await getToolOverrides(uid);
  const {config,model:saved}=await toolFor(uid,'live',body.connectionId,overrides.live,signal);
  check(config.type==='openai','NO_TOOL');
  // Connections saved before GPT-Live support still list a Realtime model.
  let model=saved;
  if(!LIVE_MODEL.test(model)){
    const meta=await describe(config,signal);
    if(!config.managed)await vault(uid).doc(config.id).update({models:meta.models,tools:meta.tools});
    model=meta.tools.live??'';
  }
  const request=liveRequest(model,body);
  const settle=await reserveCloud(config,LIVE_RESERVE);
  const session=readLiveSession(await unbilledIfRejected(settle,createLiveSession(config,request,signal)));
  const limited=usesOwnerKey(config);
  // The hosted watcher is queued before the app can join, so no session runs
  // without its time limit.
  if(limited&&hosted)try{
    await getFunctions().taskQueue('watchlive').enqueue(
      {sessionId:session.id,endsAt:Date.now()+LIVE_SECONDS*1000},{dispatchDeadlineSeconds:540});
  }catch(e){
    console.error('The voice time limit could not be queued: '+(e.code??e.name));
    await superviseLive({id:session.id,headers:cloudHeaders(config),settle,seconds:0});
    check(false,'UNAVAILABLE');
  }
  else if(limited)superviseLive({id:session.id,headers:cloudHeaders(config),settle});
  reply(res,200,{sessionId:session.id,sdp:session.sdp,model,connectionId:config.id,...(limited?{maxSeconds:LIVE_SECONDS}:{})});
}
/** Hosted counterpart of the watcher above; a lost connection is retried. */
export async function watchLive({sessionId,endsAt}){
  // Only sessions on the owner's key are watched, and that key is always here
  // even if the saved connection is removed during the call.
  const config=cloudDefaults.find(c=>c.type==='openai');
  const ended=await superviseLive({id:sessionId,headers:cloudHeaders(config),seconds:(endsAt-Date.now())/1000,
    settle:actual=>settleCloud('openai',LIVE_RESERVE,actual,sessionId)});
  check(ended,'LIVE_LOST');
}
async function image(uid,body,signal,res){
  const {connectionId,prompt,images:sources,shape='square',style}=body;
  check(typeof prompt==='string'&&prompt.trim().length>0&&prompt.length<=4000&&Object.hasOwn(SHAPES,shape));
  const images=parseImages(sources);
  const overrides=await getToolOverrides(uid);
  const {config,model}=await toolFor(uid,'image',connectionId,overrides.image,signal);
  const styledPrompt=style&&style!=='auto'?`Style: ${style}. ${prompt}`:prompt;
  let result;
  if(config.type==='bedrock'){
    // Bedrock image models (Titan, Stability) use InvokeModel, not ConverseStream
    const {width,height}=SHAPES[shape]||SHAPES.square;
    // AWS returns no usage here, so this upper price stays counted.
    const settle=await reserveCloud(config,150000);
    result=await unbilledIfRejected(settle,generateBedrockImage(config,model,{prompt:styledPrompt,width,height},signal));
  }else{
    const settle=await reserveCloud(config,config.type==='openai'?250000:150000);
    result=await unbilledIfRejected(settle,generateImage(config,model,{prompt:styledPrompt,images,shape},signal));
    const u=result.usage;
    if(config.type==='openai'&&u){
      const d=u.input_tokens_details||{};
      await settle(Math.ceil((d.text_tokens??u.input_tokens??0)*OPENAI_IMAGE_PRICE.text+(d.image_tokens??0)*OPENAI_IMAGE_PRICE.image+(u.output_tokens??0)*OPENAI_IMAGE_PRICE.output));
    }
    // Gemini bills a flat per-image price (1K, standard tier, 2026-12 pricing page).
    if(config.type==='gemini')await settle(result.images.length?(/pro-image/.test(model)?134000:34000):Math.min(150000,Math.ceil((result.usage?.totalTokenCount??0)*3)));
  }
  check(result.images.length>0,result.text?'IMAGE_REFUSED':'NO_IMAGE');
  reply(res,200,{images:result.images.slice(0,1),text:result.text,model,provider:config.name,connectionId:config.id});
}
async function speech(uid,body,signal,res){
  const {connectionId,text,voice}=body;
  check(typeof text==='string'&&text.trim().length>0&&text.length<=MAX_SPEECH_CHARS);
  check(voice==null||typeof voice==='string'&&voice.length<=40);
  const overrides=await getToolOverrides(uid);
  const {config,model}=await toolFor(uid,'speech',connectionId,overrides.speech,signal);
  // About 25 micro-USD per character bounds both providers' speech output.
  const settle=await reserveCloud(config,Math.max(1000,25*text.length));
  const out=await unbilledIfRejected(settle,synthesizeSpeech(config,model,{text,voice},signal));
  // Gemini reports tokens: text in at 0.5 and audio out at 9 micro-USD each.
  if(out.usage)await settle(Math.ceil((out.usage.promptTokenCount??0)*0.5+(out.usage.candidatesTokenCount??0)*9));
  res.writeHead(200,{'Content-Type':out.mime,'Cache-Control':'no-store','X-Oakai-Model':model,'X-Oakai-Voice':out.voice});
  res.end(out.audio);
}
async function readBody(req,limit=320000) {
  check(req.headers['content-type']?.startsWith('application/json'));
  const chunks=[];let size=0;
  // Firebase has already read the request and keeps the original bytes.
  for await(const chunk of req.rawBody?[req.rawBody]:req){size+=chunk.length;check(size<=limit,'TOO_LARGE');chunks.push(chunk)}
  const data=JSON.parse(Buffer.concat(chunks).toString('utf8'));
  check(data && typeof data==='object' && !Array.isArray(data));return data;
}
const activeChats=new Set();
const DEFAULT_REPLY=4096;
async function chat(uid,body,signal,res) {
  const {connectionId,model,messages,instructions='',maxTokens=DEFAULT_REPLY}=body;
  check(!activeChats.has(uid),'BUSY');
  activeChats.add(uid);
  let beat;
  try {
    const c=await lookup(uid,connectionId);
    check(typeof model==='string'&&model.length>0 && model.length<=256 && typeof instructions==='string'&&instructions.length<=34000);
    check(Array.isArray(messages)&&messages.length>=1&&messages.length<=80&&messages.at(-1)?.role==='user');
    check(Number.isSafeInteger(maxTokens)&&maxTokens>=256);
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
    const listed=metadata.models.find(m=>m.id===model&&m.available);
    check(listed,'MODEL_MISSING');
    let usage;
    const input={messages:items,instructions,model,signal,
      maxTokens:Math.min(maxTokens,listed.maxOutput??knownMaxOutput(c.type,model)??128000),
      onUsage:u=>{usage={...usage,...u}}};
    if(c.type==='bedrock'&&c.managed)checkApproved(c,model);
    const settle=c.type==='lmstudio'?async()=>{}:await reserveCloud(c,chatReserve(c.type,model,{
      bytes:Buffer.byteLength(JSON.stringify([instructions,items.map(m=>m.content)])),
      turns:items.length,images:imageCount,maxTokens:input.maxTokens}));
    const stream=(c.type==='lmstudio'?streamLocal:c.type==='bedrock'?streamBedrock:streamCloud)(c,input);
    res.writeHead(200,{'Content-Type':'application/x-ndjson','Cache-Control':'no-store','X-Accel-Buffering':'no'});
    res.flushHeaders();
    // A long silent think must not look like a dead connection.
    beat=setInterval(()=>res.write('\n'),20000);
    let count=0,cut=false;
    try {
      // A reply that ends at the limit is still worth keeping.
      const pieces=(async function*(){
        try{yield* stream}
        catch(e){if(e.code!=='OUTPUT_LIMIT')throw e;cut=true}
        if(!signal.aborted)await settle(chatCost(c.type,model,usage));
      })();
      for await (const chunk of pieces) {
        if(signal.aborted)return;
        if(!chunk)continue;
        // chunk is either a string (text) or {thinking: string}
        const isThinking=typeof chunk==='object'&&chunk.thinking;
        const text=isThinking?chunk.thinking:chunk;
        count+=text.length;
        const msg=isThinking?{thinking:text}:{delta:text};
        if(!res.write(JSON.stringify(msg)+'\n'))await once(res,'drain',{signal});
      }
    } catch(e) {
      // A rejected request is not billed.
      if(count===0&&REJECTED.includes(e.code))await settle(0);
      // Providers reject image input for text-only models with a generic
      // bad-request; name the actual remedy instead.
      if(imageCount>0&&count===0&&['BAD_REQUEST','BEDROCK_INPUT'].includes(e.code))check(false,'NO_VISION');
      throw e;
    }
    check(count>0,cut?'OUTPUT_LIMIT':'NO_TEXT');
    res.end(JSON.stringify(cut?{done:true,limit:true}:{done:true})+'\n');
  } finally {clearInterval(beat);activeChats.delete(uid)}
}
async function api(req,res,path,signal) {
  const token=req.headers.authorization?.match(/^Bearer (.+)$/)?.[1];
  check(token,'AUTH');
  const verified=await getAuth().verifyIdToken(token,true).catch(()=>null);
  check(verified?.uid,'AUTH');
  const uid=verified.uid;
  if(path==='/api/connections'&&req.method==='GET') {
    const [snap,local,overrides]=await Promise.all([
      vault(uid).get(),
      Promise.all(managed(uid).map(async c=>{
        try{return ownerCache.get(c.id)||await describe(c,AbortSignal.any([signal,AbortSignal.timeout(12000)]))}
        catch{return clean(c)}
      })),
      getToolOverrides(uid)
    ]);
    return reply(res,200,{connections:[...local,...snap.docs.map(d=>clean(d.data()))],toolOverrides:overrides});
  }
  check(req.method==='POST','NOT_FOUND');
  const data=await readBody(req,['/api/chat','/api/image'].includes(path)?MAX_BODY_BYTES:320000);
  if(path==='/api/chat')return chat(uid,data,signal,res);
  if(path==='/api/image')return image(uid,data,signal,res);
  if(path==='/api/speech')return speech(uid,data,signal,res);
  if(path==='/api/refresh') {
    const config=await lookup(uid,data.id);
    const result=await describe(config,signal);
    if(!config.managed)await vault(uid).doc(config.id).update({models:result.models,tools:result.tools});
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
  if(path==='/api/tool-overrides') {
    // Save explicit tool connection overrides: {image:'conn-id',speech:null,...}
    const next=mergeOverrides(await getToolOverrides(uid),data);
    for(const kind of OVERRIDE_KINDS){
      if(!data[kind])continue;
      const config=await lookup(uid,data[kind]).catch(()=>null);
      check(config&&['openai','gemini'].includes(config.type),'NO_CONNECTION');
    }
    await toolSettings(uid).set({toolOverrides:next});
    return reply(res,200,{toolOverrides:next});
  }
  if(path==='/api/live/session')return live(uid,data,signal,res);
  reply(res,404,{error:'NOT_FOUND'});
}
const LOCAL=['localhost:7357','127.0.0.1:7357'];
const ORIGINS=hosted?[`https://${env.FIREBASE_PROJECT_ID}.web.app`,`https://${env.FIREBASE_PROJECT_ID}.firebaseapp.com`]
  :LOCAL.map(h=>'http://'+h);
/** Answers one request. `serve` handles website files during development. */
export async function handle(req,res,serve) {
  const interrupt=new AbortController();
  res.on('close',()=>interrupt.abort());
  const signal=AbortSignal.any([interrupt.signal,AbortSignal.timeout(req.url==='/api/chat'?1800000:180000)]);
  try {
    // Hosted requests are authorized by their token; the host check protects the
    // development server from other websites.
    check(hosted||LOCAL.includes(req.headers.host),'HOST');
    const {origin}=req.headers;
    if(origin)check(ORIGINS.includes(origin),'HOST');
    const path=new URL(req.url,'http://localhost:7357').pathname;
    if(hosted){
      // The website and the gateway have different addresses on Firebase.
      res.setHeader('Vary','Origin');
      if(origin){
        res.setHeader('Access-Control-Allow-Origin',origin);
        res.setHeader('Access-Control-Expose-Headers','X-Oakai-Model, X-Oakai-Voice');
      }
      if(req.method==='OPTIONS'){
        res.writeHead(204,{'Access-Control-Allow-Methods':'GET, POST','Access-Control-Allow-Headers':'Authorization, Content-Type','Access-Control-Max-Age':'3600'});
        return res.end();
      }
    }
    res.setHeader('X-Content-Type-Options','nosniff');
    res.setHeader('Referrer-Policy','no-referrer');
    res.setHeader('X-Frame-Options','DENY');
    if(path.startsWith('/api/'))return await api(req,res,path,signal);
    if(!serve)return reply(res,404,{error:'NOT_FOUND'});
    if(req.method==='GET'||req.method==='HEAD')return serve(path,res);
    reply(res,405,{error:'METHOD'});
  } catch(e) {
    if(res.destroyed||res.writableEnded)return;
    const error=/^[A-Z_]{2,35}$/.test(e.code)?e.code:'UNAVAILABLE';
    if(res.headersSent)res.end(JSON.stringify({error})+'\n');
    else reply(res,error==='AUTH'?401:error==='NO_CONNECTION'||error==='HOST'?403:400,{error});
  }
}
