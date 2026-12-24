import { check, env } from './local.mjs';
import { parseCloudStream } from './cloud-stream.mjs';
import { anthropicTurn, geminiTurn, openaiResponsesTurn } from './images.mjs';
import { classifyAnthropic, classifyGemini, classifyOpenAI } from './catalog.mjs';
import { imageRequest, readGeminiAudio, readImageResponse, speechRequest } from './media.mjs';

const services={
  openai:{name:'OpenAI',base:'https://api.openai.com/v1'},
  anthropic:{name:'Anthropic',base:'https://api.anthropic.com/v1'},
  gemini:{name:'Gemini',base:'https://generativelanguage.googleapis.com/v1beta'},
};
export const cloudDefaults=Object.entries(services).map(([type,{name}])=>({
  type,name,id:'owner-'+type,managed:true,token:env[type.toUpperCase()+'_API_KEY'],
  modelId:env[type.toUpperCase()+'_MODEL_ID']?.replace(/^models\//,''),
  project:type==='openai'?env.OPENAI_PROJECT_ID:undefined
}));
export function cloudHeaders(c) {
  return c.type==='gemini'?{'x-goog-api-key':c.token}
    :c.type==='anthropic'?{'x-api-key':c.token,'anthropic-version':'2023-06-01'}
    :{Authorization:'Bearer '+c.token,...(c.project?{'OpenAI-Project':c.project}:{})};
}
async function request(c,part,signal,body) {
  check(Object.hasOwn(services,c.type),'PROVIDER');
  const response=await fetch(services[c.type].base+part,{signal,redirect:'error',
    method:body?'POST':'GET',headers:{...cloudHeaders(c),'Content-Type':'application/json'},
    body:body?JSON.stringify(body):undefined});
  if (!response.ok) {
    const detail=await response.json().catch(()=>({}));
    const reason=detail?.error?.code||detail?.error?.type;
    const code=({400:'BAD_REQUEST',401:'BAD_KEY',403:'ACCESS',404:'MODEL_MISSING',429:'QUOTA'})[response.status]||'PROVIDER';
    if (reason==='insufficient_quota'||reason==='billing_error')check(false,'QUOTA');
    check(false,code);
  }
  return response;
}

// The whole catalog is classified so media tools can be chosen per task.
// A pinned modelId only chooses which chat model starts enabled.
export async function listCloud(c,signal) {
  let rows=[];
  if(c.type==='gemini'){
    let token='',pages=0;
    do{
      const page=await (await request(c,'/models?pageSize=1000'+(token?'&pageToken='+encodeURIComponent(token):''),signal)).json();
      rows.push(...(page.models||[]).map(m=>classifyGemini(m)));
      token=page.nextPageToken;
    }while(token&&++pages<10);
  }else{
    const page=await (await request(c,'/models'+(c.type==='anthropic'?'?limit=1000':''),signal)).json();
    rows=(page.data||[]).map(m=>c.type==='openai'?classifyOpenAI(m):classifyAnthropic(m));
  }
  // A pinned id missing from the list (for example a fine-tune) is looked up directly.
  if(c.modelId&&!rows.some(r=>r.id===c.modelId)){
    const m=await (await request(c,'/models/'+encodeURIComponent(c.modelId),signal)).json();
    const row=c.type==='openai'?classifyOpenAI(m):c.type==='anthropic'?classifyAnthropic(m):classifyGemini(m);
    rows.push({...row,id:c.modelId,kind:row.kind==='other'?'chat':row.kind});
  }
  return rows.filter(r=>r.kind!=='other').map(r=>({...r,streaming:true,
    enabled:r.kind==='chat'&&(c.modelId?r.id===c.modelId:false)}));
}
export async function generateImage(c,model,input,signal){
  const {path,body}=imageRequest(c.type,model,input);
  const json=await (await request(c,path,signal,body)).json();
  return readImageResponse(c.type,json);
}
export async function createLiveSession(c,body,signal){
  return (await request(c,'/live/sessions',signal,body)).json();
}
export async function synthesizeSpeech(c,model,input,signal){
  const {path,body,voice}=speechRequest(c.type,model,input);
  const res=await request(c,path,signal,body);
  if(c.type==='openai')return {audio:Buffer.from(await res.arrayBuffer()),mime:'audio/mpeg',voice};
  const json=await res.json();
  return {audio:readGeminiAudio(json),mime:'audio/wav',voice,usage:json.usageMetadata};
}
export async function* streamCloud(c,{model,messages,instructions,maxTokens,signal,onUsage}) {
  let body,path;
  if(c.type==='openai') {
    path='/responses';
    body={model,input:messages.map(openaiResponsesTurn),stream:true,store:false,max_output_tokens:maxTokens,
      // GPT-4 models reject reasoning settings.
      ...(/^gpt-4/.test(model)?{}:{reasoning:{effort:'medium',summary:'auto'}}),
      ...(instructions?{instructions}:{})};
  }else if(c.type==='anthropic'){
    path='/messages';
    body={model,messages:messages.map(anthropicTurn),stream:true,max_tokens:maxTokens,
      // Enable extended thinking for Claude 4.6+ models
      thinking:{type:'adaptive'},
      ...(instructions?{system:instructions}:{})};
  }else{
    path='/models/'+encodeURIComponent(model)+':streamGenerateContent?alt=sse';
    body={contents:messages.map(geminiTurn),
      generationConfig:{maxOutputTokens:maxTokens},...(instructions?{systemInstruction:{parts:[{text:instructions}]}}:{})};
  }
  const res=await request(c,path,signal,body);
  yield* parseCloudStream(res.body,onUsage);
}
