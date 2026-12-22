import { check, env } from './local.mjs';
import { parseCloudStream } from './cloud-stream.mjs';
import { anthropicTurn, geminiTurn, openaiResponsesTurn } from './images.mjs';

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
async function request(c,part,signal,body) {
  check(Object.hasOwn(services,c.type),'PROVIDER');
  const credentials=c.type==='gemini'?{'x-goog-api-key':c.token}
    :c.type==='anthropic'?{'x-api-key':c.token,'anthropic-version':'2023-06-01'}
    :{Authorization:'Bearer '+c.token,...(c.project?{'OpenAI-Project':c.project}:{})};
  const response=await fetch(services[c.type].base+part,{signal,redirect:'error',
    method:body?'POST':'GET',headers:{...credentials,'Content-Type':'application/json'},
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

export async function listCloud(c,signal) {
  const suffix=c.modelId?'/'+encodeURIComponent(c.modelId):c.type==='gemini'?'?pageSize=100':c.type==='anthropic'?'?limit=100':'';
  const result=await (await request(c,'/models'+suffix,signal)).json();
  const rows=c.modelId?[result]:(result.data||result.models||[]);
  return rows.flatMap(m=>{
    const id=c.modelId||m.id||m.name?.replace(/^models\//,'');
    if(!id || c.type==='gemini'&&!m.supportedGenerationMethods?.includes('generateContent'))return [];
    if(c.type==='openai'&&!c.modelId&&(!/^(gpt-|chat-|o[0-9])/.test(id)||/audio|image|realtime|transcribe|tts|search-preview/.test(id)))return [];
    return [{id,name:m.display_name||m.displayName||id,streaming:true,enabled:!!c.modelId}];
  });
}
export async function* streamCloud(c,{model,messages,instructions,maxTokens,signal}) {
  let body,path;
  if(c.type==='openai') {
    path='/responses';
    body={model,input:messages.map(openaiResponsesTurn),stream:true,store:false,max_output_tokens:maxTokens,...(instructions?{instructions}:{})};
  }else if(c.type==='anthropic'){
    path='/messages';
    body={model,messages:messages.map(anthropicTurn),stream:true,max_tokens:maxTokens,...(instructions?{system:instructions}:{})};
  }else{
    path='/models/'+encodeURIComponent(model)+':streamGenerateContent?alt=sse';
    body={contents:messages.map(geminiTurn),
      generationConfig:{maxOutputTokens:maxTokens},...(instructions?{systemInstruction:{parts:[{text:instructions}]}}:{})};
  }
  const res=await request(c,path,signal,body);
  yield* parseCloudStream(res.body);
}
