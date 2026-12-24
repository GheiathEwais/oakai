import { readFileSync } from 'node:fs';
import { parseEnv } from 'node:util';
import { join } from 'node:path';
import { homedir } from 'node:os';
import { execFileSync } from 'node:child_process';
import { createCipheriv, createDecipheriv, randomBytes } from 'node:crypto';
import { chatCompletionsTurn } from './images.mjs';
import { check } from './check.mjs';
import { createLedger } from './spend.mjs';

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

// Development caps for calls on the owner's own keys, in micro-USD. The owner
// set US$5 for each direct provider and US$10 of AWS credit on 2026-12-24.
// They apply to every connection that uses one of these keys, including a
// test user's.
const million=1000000;
const reserve=createLedger(join(configDir,'spend.json'),
  {openai:5*million,anthropic:5*million,gemini:5*million,bedrock:10*million});
const ownerKeys=new Set([env.OPENAI_API_KEY,env.ANTHROPIC_API_KEY,env.GEMINI_API_KEY,aws.token].filter(Boolean));
export const usesOwnerKey=config=>ownerKeys.has(config.token);
/** Returns a function that settles the reservation to the real cost. */
export function reserveCloud(config,amount){
  return usesOwnerKey(config)?reserve(config.type,amount):()=>{};
}
export function checkApproved(config,model){
  check(config.modelId===env.OAKAI_APPROVED_PROFILE&&config.modelId===model
    &&/^us\.anthropic\.claude-haiku-5-5/.test(model),'TEST_POLICY');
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
    ...(m.max_context_length>0?{maxOutput:m.max_context_length}:{}),
    ...(m.capabilities?.vision!=null?{vision:m.capabilities.vision}:{})}])).values()];
}
export async function* streamLocal(config,{model,messages,instructions,maxTokens,signal}) {
  const turns=messages.map(chatCompletionsTurn);
  const list=instructions?[{role:'system',content:instructions},...turns]:turns;
  const res=await request(config,'/v1/chat/completions',signal,{model,messages:list,stream:true,max_tokens:maxTokens});
  let pending='',cut=false;
  for await(const chunk of res.body.pipeThrough(new TextDecoderStream())) {
    const lines=(pending+chunk).split('\n'); pending=lines.pop();
    for (const line of lines) {
      if(!line.startsWith('data:'))continue;
      const data=line.slice(5).trim();
      if(data==='[DONE]'){check(!cut,'OUTPUT_LIMIT');return;}
      if(!data)continue;
      const event=JSON.parse(data);
      check(!event.error,'LM_UNAVAILABLE');
      if(event.choices?.[0]?.finish_reason==='length')cut=true;
      const delta=event.choices?.[0]?.delta;
      const thinking=delta?.reasoning_content||delta?.reasoning;
      if(typeof thinking==='string'&&thinking)yield {thinking};
      if(delta?.content)yield delta.content;
    }
  }
  check(pending.trim()==='data: [DONE]','STREAM_LOST');
  check(!cut,'OUTPUT_LIMIT');
}
