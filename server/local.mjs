import { readFileSync, writeFileSync, existsSync, renameSync } from 'node:fs';
import { parseEnv } from 'node:util';
import { join } from 'node:path';
import { homedir } from 'node:os';
import { execFileSync } from 'node:child_process';
import { createCipheriv, createDecipheriv, randomBytes } from 'node:crypto';
import { chatCompletionsTurn } from './images.mjs';
import { check } from './check.mjs';

export const configDir = join(homedir(),'.config','oakai');
export const env = parseEnv(readFileSync(join(configDir,'.env'),'utf8'));
export { check };
check(env.FIREBASE_PROJECT_ID==='oakai-app' && env.OAKAI_OWNER_UID, 'SETUP');
const profile = env.BEDROCK_MODEL_ID;
export const lm = {
  type:'lmstudio', id:'owner-lm', name:'LM Studio', token:env.LM_STUDIO_API_TOKEN,
  modelId:env.LM_STUDIO_MODEL_ID, baseUrl:env.LM_STUDIO_BASE_URL, managed:true
};
export const aws = {
  type:'bedrock',id:'owner-aws', name:'Amazon Bedrock', token:env.AWS_BEARER_TOKEN_BEDROCK,
  modelId:profile,region:env.AWS_REGION,managed:true,
  allowCrossRegion:env.BEDROCK_ALLOW_CROSS_REGION==='true' && profile===env.OAKAI_APPROVED_PROFILE
};

// A conservative allowance for this explicitly approved development profile only.
// Reserve before sending even if the request fails. Never use floats for the ledger.
export function reserveTest(config, input) {
  check(config.modelId===env.OAKAI_APPROVED_PROFILE && config.modelId===input.model
    && /^us\.anthropic\.claude-haiku-5-5/.test(input.model)
    && env.OAKAI_TEST_CURRENCY==='USD' && env.OAKAI_TEST_PROVIDER==='bedrock', 'TEST_POLICY');
  const file = join(configDir, 'bedrock-reservations.json');
  const previous = existsSync(file) ? JSON.parse(readFileSync(file,'utf8')) : {microUSD:0,calls:0};
  const limit = Math.min(1000000,Math.floor(Number(env.OAKAI_TEST_MAX_SPEND)*1000000));
  const text = input.messages.map(m=>({role:m.role,content:m.content}));
  const images = input.messages.reduce((n,m)=>n+(m.images?.length??0),0);
  const bytes = Buffer.byteLength(JSON.stringify([input.instructions,text]));
  // A downscaled image is at most ~1,600 input tokens; reserve 13,000 micro-USD
  // each so image turns stay conservative without counting base64 as text.
  const amount = 2*(bytes+1024+64*input.messages.length) + 10*input.maxTokens + 13000*images;
  check(Number.isSafeInteger(previous.microUSD) && previous.microUSD>=0 &&
    Number.isSafeInteger(amount) && amount>0 && amount+previous.microUSD<=limit, 'TEST_BUDGET');
  writeFileSync(file+'.new',JSON.stringify({microUSD:previous.microUSD+amount,calls:previous.calls+1}));
  renameSync(file+'.new',file);
}

// The owner's OpenAI, Anthropic and Gemini keys share one development cap
// (US$1 combined). Any connection that reuses one of those keys, including a
// test user's, reserves an upper estimate first and settles to the reported
// usage afterwards (which can be higher), so a failed or cancelled call still
// counts its reserve.
const ownerKeys=new Set([env.OPENAI_API_KEY,env.ANTHROPIC_API_KEY,env.GEMINI_API_KEY].filter(Boolean));
const cloudLedger=join(configDir,'cloud-reservations.json');
function ledger(update){
  const previous=existsSync(cloudLedger)?JSON.parse(readFileSync(cloudLedger,'utf8')):{microUSD:0,calls:0};
  check(Number.isSafeInteger(previous.microUSD)&&previous.microUSD>=0,'TEST_BUDGET');
  const next=update(previous);
  writeFileSync(cloudLedger+'.new',JSON.stringify(next));
  renameSync(cloudLedger+'.new',cloudLedger);
}
export const usesOwnerKey=config=>ownerKeys.has(config.token);
export function reserveCloud(config,amount){
  if(!ownerKeys.has(config.token))return ()=>{};
  check(Number.isSafeInteger(amount)&&amount>0,'TEST_POLICY');
  ledger(p=>{check(p.microUSD+amount<=1000000,'TEST_BUDGET');return {microUSD:p.microUSD+amount,calls:p.calls+1}});
  let settled=false;
  return actual=>{
    if(settled||!Number.isSafeInteger(actual)||actual<0)return;
    settled=true;
    ledger(p=>({...p,microUSD:Math.max(0,p.microUSD-amount+actual)}));
  };
}

let key;
function readKey() {
  if (key) return key;
  check(process.platform==='win32','KEY_UNAVAILABLE');
  const script = '$ErrorActionPreference="Stop"; Add-Type -AssemblyName System.Security; '+
    '$file=Join-Path $HOME ".config\\oakai\\provider-key.dpapi"; '+
    '$data=[Security.Cryptography.ProtectedData]::Unprotect([IO.File]::ReadAllBytes($file),$null,[Security.Cryptography.DataProtectionScope]::CurrentUser); '+
    '[Console]::OpenStandardOutput().Write($data,0,$data.Length)';
  const bytes=execFileSync(join(process.env.SystemRoot,'System32','WindowsPowerShell','v1.0','powershell.exe'),
    ['-NoProfile','-NonInteractive','-Command',script],{windowsHide:true,timeout:12000,stdio:['ignore','pipe','ignore']});
  check(bytes.length===32,'KEY_UNAVAILABLE');
  key=bytes;
  return key;
}
export function seal(token, context) {
  const nonce=randomBytes(12), cipher=createCipheriv('aes-256-gcm',readKey(),nonce);
  cipher.setAAD(Buffer.from(context));
  const data=Buffer.concat([cipher.update(token,'utf8'),cipher.final()]);
  return Buffer.concat([nonce,cipher.getAuthTag(),data]).toString('base64');
}
export function openSecret(box, context) {
  const data=Buffer.from(box,'base64');
  const d=createDecipheriv('aes-256-gcm',readKey(),data.subarray(0,12));
  d.setAuthTag(data.subarray(12,28));
  d.setAAD(Buffer.from(context));
  return Buffer.concat([d.update(data.subarray(28)),d.final()]).toString('utf8');
}

async function request(config, path, signal, body) {
  const url = new URL(config.baseUrl);
  check(url.pathname==='/' && !url.search && !url.hash && !url.username && !url.password &&
    (url.protocol==='https:' || (url.protocol==='http:' &&
      /^(localhost|127\.0\.0\.1|10\.\d+\.\d+\.\d+|192\.168\.\d+\.\d+|172\.(1[6-9]|2\d|3[01])\.\d+\.\d+)$/.test(url.hostname))), 'LM_ADDRESS');
  url.pathname=path;
  const response = await fetch(url,{method:body?'POST':'GET',signal,redirect:'error',
    headers:{Authorization:'Bearer '+config.token,'Content-Type':'application/json'},
    body:body?JSON.stringify(body):undefined});
  check(response.ok,response.status===401||response.status===403?'LM_ACCESS'
    :response.status===400||response.status===422?'BAD_REQUEST':'LM_UNAVAILABLE');
  return response;
}
export async function listLocal(config,signal) {
  const response = await request(config,'/api/v1/models',signal);
  const models = (await response.json()).models.filter(m=>m.type==='llm' && m.key);
  return [...new Map(models.map(m=>[m.key,{id:m.key,name:m.display_name||m.key,enabled:m.key===config.modelId,
    streaming:true,available:true,crossRegion:false,
    ...(m.capabilities?.vision!=null?{vision:m.capabilities.vision}:{})}])).values()];
}
export async function* streamLocal(config,{model,messages,instructions,maxTokens,signal}) {
  const turns=messages.map(chatCompletionsTurn);
  const list=instructions?[{role:'system',content:instructions},...turns]:turns;
  const res=await request(config,'/v1/chat/completions',signal,{model,messages:list,stream:true,max_tokens:maxTokens});
  let pending='';
  for await(const chunk of res.body.pipeThrough(new TextDecoderStream())) {
    const lines=(pending+chunk).split('\n'); pending=lines.pop();
    for (const line of lines) {
      if(!line.startsWith('data:'))continue;
      const data=line.slice(5).trim();
      if(data==='[DONE]')return;
      if(!data)continue;
      const event=JSON.parse(data);
      check(!event.error,'LM_UNAVAILABLE');
      const delta=event.choices?.[0]?.delta;
      const thinking=delta?.reasoning_content||delta?.reasoning;
      if(typeof thinking==='string'&&thinking)yield {thinking};
      if(delta?.content)yield delta.content;
    }
  }
  check(pending.trim()==='data: [DONE]','STREAM_LOST');
}
