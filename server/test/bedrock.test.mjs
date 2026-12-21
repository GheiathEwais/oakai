import test from 'node:test';
import assert from 'node:assert/strict';
import {converseInput,profileRoute} from '../bedrock.mjs';

test('require a final user message for Converse',()=>{
  assert.throws(()=>converseInput({model:'x',messages:[]}),{code:'BEDROCK_INPUT'});
  assert.throws(()=>converseInput({messages:[{role:'assistant',content:'hi'}]}),{code:'BEDROCK_INPUT'});
});
test('keep instructions separate and coalesce consecutive user turns',()=>{
  const input=converseInput({model:'x',messages:[{role:'user',content:'one'},{role:'user',content:'two'}],maxTokens:120,instructions:'short'});
  assert.equal(input.messages.length,1);
  assert.equal(input.messages[0].content[0].text,'one\n\ntwo');
  assert.equal(input.inferenceConfig.maxTokens,120);
  assert.equal(input.system[0].text,'short');
});
test('reject inactive and unknown routes',()=>{
  assert.equal(profileRoute({status:'INACTIVE'},'us-east-1'),null);
  assert.equal(profileRoute({},'us-east-1'),null);
});
