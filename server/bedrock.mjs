import {
  BedrockClient, GetFoundationModelCommand, GetInferenceProfileCommand,
  ListFoundationModelsCommand, ListInferenceProfilesCommand,
} from '@aws-sdk/client-bedrock';
import { BedrockRuntimeClient, ConverseStreamCommand, InvokeModelCommand } from '@aws-sdk/client-bedrock-runtime';
import { bedrockImageBlocks } from './images.mjs';

const messages = {
  OUTPUT_LIMIT: 'The reply reached its token limit.',
  BEDROCK_CONFIG: 'Provide a Bedrock API key and a valid AWS Region.',
  BEDROCK_INPUT: 'Check the messages and generation settings for this model.',
  BEDROCK_MODEL: 'Choose an available text model that supports streaming.',
  BEDROCK_PROFILE: 'Unable to verify the inference profile and its destinations.',
  BEDROCK_CROSS_REGION: 'This inference profile requires cross-region access.',
  BEDROCK_ACCESS: 'Check the Bedrock API key and permissions for this operation.',
  BEDROCK_THROTTLED: 'Bedrock has reached a request or quota limit.',
  BEDROCK_FILTERED: 'Bedrock filtered this response.',
  BEDROCK_STREAM: 'Bedrock did not finish a text response.',
  BEDROCK_UNAVAILABLE: 'Unable to reach the Bedrock service.',
  BEDROCK_IMAGE: 'The image model did not return a valid image.',
  ABORT_ERR: 'Request cancelled.',
};

class BedrockError extends Error {
  constructor(code) {
    super(messages[code]);
    this.code = code;
    if (code === 'ABORT_ERR') this.name = 'AbortError';
  }
}

// Never forward SDK errors, request objects, model input or exception payloads.
function safeError(error, signal) {
  if (signal?.aborted || error?.name === 'AbortError') return new BedrockError('ABORT_ERR');
  if (error instanceof BedrockError) return error;
  const status = error?.$metadata?.httpStatusCode;
  if ([401, 403].includes(status) || error?.name === 'AccessDeniedException') return new BedrockError('BEDROCK_ACCESS');
  if (status === 429 || ['ThrottlingException', 'ServiceQuotaExceededException'].includes(error?.name)) {
    return new BedrockError('BEDROCK_THROTTLED');
  }
  if (status === 404) return new BedrockError('BEDROCK_MODEL');
  if (error?.name === 'ValidationException') return new BedrockError('BEDROCK_INPUT');
  return new BedrockError('BEDROCK_UNAVAILABLE');
}

const regionPattern = /^[a-z]{2}-(?:gov-)?[a-z]+-\d+$/;
const modelPattern = /^[a-z0-9-]+(?:\.[a-z0-9-]+)+(?:[:][a-z0-9-]+){0,2}$/;
const profilePattern = /^[A-Za-z0-9][A-Za-z0-9.:-]{0,255}$/;
const foundationArn = /^arn:(aws(?:-us-gov|-cn)?):bedrock:([a-z0-9-]*)::foundation-model\/(.+)$/;

function partition(region) {
  if (region.startsWith('us-gov-')) return 'aws-us-gov';
  return region.startsWith('cn-') ? 'aws-cn' : 'aws';
}

export function bedrockOptions({ region, token } = {}, runtime = false) {
  if (typeof region !== 'string' || !regionPattern.test(region) ||
      typeof token !== 'string' || !/^[!-~]+$/.test(token)) {
    throw new BedrockError('BEDROCK_CONFIG');
  }
  const suffix = region.startsWith('cn-') ? 'amazonaws.com.cn' : 'amazonaws.com';
  return {
    region,
    endpoint: `https://${runtime ? 'bedrock-runtime' : 'bedrock'}.${region}.${suffix}`,
    token: { token },
    authSchemePreference: ['httpBearerAuth'],
    httpAuthSchemeProvider: () => [{ schemeId: 'smithy.api#httpBearerAuth' }],
    // Prevent the default credential chain running even if SDK signing behavior changes.
    credentials: async () => { throw new BedrockError('BEDROCK_CONFIG'); },
    maxAttempts: 1,
    requestHandler: { connectionTimeout: 10_000, socketTimeout: 120_000 },
  };
}

function validModel(model) {
  return modelPattern.test(model?.modelId) && model.inputModalities?.includes('TEXT') &&
    model.outputModalities?.includes('TEXT') && model.responseStreamingSupported === true &&
    !/(?:embed|rerank|safeguard|guard-|sonic)/i.test(model.modelId);
}

// A profile's name or ID is insufficient, particularly for application profiles.
// Every destination must refer to the same foundation model in the same partition.
export function profileRoute(profile, region) {
  if (!profile?.inferenceProfileId || !profilePattern.test(profile.inferenceProfileId) ||
      profile.status !== 'ACTIVE' || !['SYSTEM_DEFINED', 'APPLICATION'].includes(profile.type) ||
      !Array.isArray(profile.models) || !profile.models.length) return null;
  let modelId;
  let crossRegion = profile.type === 'SYSTEM_DEFINED';
  for (const { modelArn } of profile.models) {
    const match = foundationArn.exec(modelArn);
    if (!match || match[1] !== partition(region) ||
        (match[2] && (!regionPattern.test(match[2]) || partition(match[2]) !== match[1])) ||
        !modelPattern.test(match[3]) || (modelId && modelId !== match[3])) return null;
    modelId = match[3];
    // The regionless ARN used for global inference also requires explicit consent.
    if (match[2] !== region) crossRegion = true;
  }
  return { modelId, crossRegion };
}

function directAvailable(model, region) {
  const arn = foundationArn.exec(model?.modelArn);
  return arn && arn[1] === partition(region) && arn[2] === region && arn[3] === model.modelId &&
    model.inferenceTypesSupported?.includes('ON_DEMAND') &&
    (model.modelId !== 'anthropic.claude-haiku-5-5' || region === 'eu-west-2');
}

// AWS lists the Haiku 5.5 base model for in-region use only in London. A US
// profile can be verified even if its base model is absent from the US catalog.
// https://docs.aws.amazon.com/bedrock/latest/userguide/model-card-anthropic-claude-haiku-5-5.html
function supportsProfile(route, foundation) {
  if (foundation) return foundation.modelId === route.modelId && validModel(foundation);
  return route.modelId === 'anthropic.claude-haiku-5-5';
}

export function bedrockCatalog(config, foundations, profiles) {
  const byId = new Map(foundations.map(model => [model.modelId, model]));
  const rows = new Map();
  function add(id, name, crossRegion) {
    rows.set(id, { id, name: name || id, streaming: true, crossRegion,
      enabled: !crossRegion || config.allowCrossRegion === true });
  }
  for (const model of byId.values()) {
    if (!validModel(model) || !directAvailable(model, config.region)) continue;
    add(config.modelId === model.modelArn ? model.modelArn : model.modelId, model.modelName, false);
  }
  for (const profile of profiles) {
    const route = profileRoute(profile, config.region);
    if (!route || !supportsProfile(route, byId.get(route.modelId))) continue;
    const id = config.modelId && config.modelId === profile.inferenceProfileArn
      ? profile.inferenceProfileArn : profile.inferenceProfileId;
    add(id, profile.inferenceProfileName, route.crossRegion);
  }
  return [...rows.values()];
}

function isProfile(id, region) {
  if (typeof id !== 'string' || !id || id.length > 512) throw new BedrockError('BEDROCK_MODEL');
  if (id.startsWith('arn:')) {
    const prefix = `arn:${partition(region)}:bedrock:${region}:`;
    if (!id.startsWith(prefix)) throw new BedrockError('BEDROCK_MODEL');
    if (foundationArn.test(id)) return false;
    if (/^\d{12}:(?:application-)?inference-profile\/[\w.:-]+$/.test(id.slice(prefix.length))) return true;
    throw new BedrockError('BEDROCK_PROFILE');
  }
  if (!profilePattern.test(id)) throw new BedrockError('BEDROCK_MODEL');
  // This selects the metadata operation only. Authorization uses AWS's response.
  return !id.includes('.') || /^(?:[a-z]{2}|apac|global|us-gov)\./.test(id);
}

async function getFoundation(client, id, signal) {
  const { modelDetails } = await client.send(new GetFoundationModelCommand({ modelIdentifier: id }),
    { abortSignal: signal });
  if (!modelDetails || ![modelDetails.modelId, modelDetails.modelArn].includes(id)) {
    throw new BedrockError('BEDROCK_MODEL');
  }
  return modelDetails;
}

async function getProfile(client, id, signal) {
  const profile = await client.send(new GetInferenceProfileCommand({ inferenceProfileIdentifier: id }),
    { abortSignal: signal });
  if (![profile.inferenceProfileId, profile.inferenceProfileArn].includes(id)) {
    throw new BedrockError('BEDROCK_PROFILE');
  }
  return profile;
}

async function discover(client, signal) {
  const profiles = [];
  const seen = new Set();
  let nextToken;
  do {
    const page = await client.send(new ListInferenceProfilesCommand({ maxResults: 1000, nextToken }),
      { abortSignal: signal });
    profiles.push(...(page.inferenceProfileSummaries ?? []));
    nextToken = page.nextToken;
    if (seen.has(nextToken)) throw new BedrockError('BEDROCK_UNAVAILABLE');
    seen.add(nextToken);
  } while (nextToken);
  return profiles;
}

// IAM can allow Get on one resource without granting the corresponding List.
async function optionalList(request) {
  try { return await request; }
  catch (error) {
    if (error.name === 'AccessDeniedException') return null;
    throw error;
  }
}

export async function listBedrock(config, signal) {
  const client = new BedrockClient(bedrockOptions(config));
  try {
    signal?.throwIfAborted();
    const [models, listed] = await Promise.all([
      optionalList(client.send(new ListFoundationModelsCommand({}), { abortSignal: signal })),
      optionalList(discover(client, signal)),
    ]);
    const foundations = models?.modelSummaries ?? [];
    const profiles = listed ?? [];
    const id = config.modelId;
    if (id && isProfile(id, config.region)) {
      let profile = profiles.find(p => [p.inferenceProfileId, p.inferenceProfileArn].includes(id));
      if (!profile) {
        profile = await getProfile(client, id, signal);
        profiles.push(profile);
      }
      const route = profileRoute(profile, config.region);
      if (!route) throw new BedrockError('BEDROCK_PROFILE');
      if (!supportsProfile(route) && !foundations.some(m => m.modelId === route.modelId)) {
        foundations.push(await getFoundation(client, route.modelId, signal));
      }
    } else if (id && !foundations.some(m => [m.modelId, m.modelArn].includes(id))) {
      foundations.push(await getFoundation(client, id, signal));
    }
    if (!id && !models && !listed) throw new BedrockError('BEDROCK_ACCESS');
    return bedrockCatalog(config, foundations, profiles);
  } catch (error) { throw safeError(error, signal); }
  finally { client.destroy(); }
}

export function converseInput({ model, messages, instructions, maxTokens }) {
  if (!Array.isArray(messages) || messages[0]?.role !== 'user' || messages.at(-1)?.role !== 'user' ||
      (instructions != null && typeof instructions !== 'string') ||
      (maxTokens != null && (!Number.isSafeInteger(maxTokens) || maxTokens < 1))) {
    throw new BedrockError('BEDROCK_INPUT');
  }
  const turns = [];
  for (const turn of messages) {
    if (!['user', 'assistant'].includes(turn?.role) || typeof turn.content !== 'string' || !turn.content.trim()) {
      throw new BedrockError('BEDROCK_INPUT');
    }
    // Converse requires alternating roles; merge repeats, keeping images
    // ahead of the text they belong to.
    const images = bedrockImageBlocks(turn.images);
    if (turns.at(-1)?.role === turn.role) {
      const content = turns.at(-1).content;
      content.at(-1).text += '\n\n' + turn.content;
      content.splice(content.length - 1, 0, ...images);
    } else turns.push({ role: turn.role, content: [...images, { text: turn.content }] });
  }
  const input = { modelId: model, messages: turns };
  if (instructions?.trim()) input.system = [{ text: instructions }];
  if (maxTokens != null) input.inferenceConfig = { maxTokens };
  return input;
}

export async function* bedrockText(events, signal, onUsage) {
  let stopped = false;
  let cut = false;
  let hasText = false;
  if (!events) throw new BedrockError('BEDROCK_STREAM');
  for await (const event of events) {
    if (signal?.aborted) throw new BedrockError('ABORT_ERR');
    if (event.throttlingException) throw new BedrockError('BEDROCK_THROTTLED');
    if (event.validationException) throw new BedrockError('BEDROCK_INPUT');
    if (Object.keys(event).some(key => key.endsWith('Exception'))) throw new BedrockError('BEDROCK_STREAM');
    if (event.messageStop) {
      const reason = event.messageStop.stopReason;
      if (['guardrail_intervened', 'content_filtered'].includes(reason)) throw new BedrockError('BEDROCK_FILTERED');
      if (stopped || !['end_turn', 'stop_sequence', 'max_tokens'].includes(reason)) throw new BedrockError('BEDROCK_STREAM');
      stopped = true;
      cut = reason === 'max_tokens';
    }
    // Usage follows the stop event.
    const usage = event.metadata?.usage;
    if (usage) onUsage?.({ input: usage.inputTokens, output: usage.outputTokens });
    const text = event.contentBlockDelta?.delta?.text;
    if (typeof text === 'string' && text.length) {
      if (stopped) throw new BedrockError('BEDROCK_STREAM');
      hasText = true;
      yield text;
    }
  }
  if (cut) throw new BedrockError('OUTPUT_LIMIT');
  if (!stopped || !hasText) throw new BedrockError('BEDROCK_STREAM');
}

export async function* streamBedrock(config, request) {
  const { model, signal } = request;
  const input = converseInput(request);
  const control = new BedrockClient(bedrockOptions(config));
  let runtime;
  try {
    signal?.throwIfAborted();
    if (isProfile(model, config.region)) {
      const profile = await getProfile(control, model, signal);
      const route = profileRoute(profile, config.region);
      if (!route) throw new BedrockError('BEDROCK_PROFILE');
      if (route.crossRegion && config.allowCrossRegion !== true) throw new BedrockError('BEDROCK_CROSS_REGION');
      if (!supportsProfile(route) && !supportsProfile(route, await getFoundation(control, route.modelId, signal))) {
        throw new BedrockError('BEDROCK_MODEL');
      }
    } else {
      const details = await getFoundation(control, model, signal);
      if (!validModel(details) || !directAvailable(details, config.region)) throw new BedrockError('BEDROCK_MODEL');
    }
    runtime = new BedrockRuntimeClient(bedrockOptions(config, true));
    const { stream } = await runtime.send(new ConverseStreamCommand(input), { abortSignal: signal });
    yield* bedrockText(stream, signal, request.onUsage);
  } catch (error) { throw safeError(error, signal); }
  finally {
    control.destroy();
    runtime?.destroy();
  }
}

export async function generateBedrockImage(config, model, { prompt, width = 1024, height = 1024 }, signal) {
  const isTitan = model.startsWith('amazon.titan-image');
  const body = isTitan
    ? {
        taskType: 'TEXT_IMAGE',
        textToImageParams: { text: prompt },
        imageGenerationConfig: {
          numberOfImages: 1,
          quality: 'standard',
          height,
          width,
          seed: Math.floor(Math.random() * 2147483647),
        },
      }
    : { prompt };

  let runtime;
  try {
    signal?.throwIfAborted();
    runtime = new BedrockRuntimeClient(bedrockOptions(config, true));
    const response = await runtime.send(
      new InvokeModelCommand({
        modelId: model,
        body: JSON.stringify(body),
        contentType: 'application/json',
        accept: 'application/json',
      }),
      { abortSignal: signal }
    );
    const result = JSON.parse(new TextDecoder().decode(response.body));
    if (!Array.isArray(result.images) || !result.images.length) {
      throw new BedrockError('BEDROCK_IMAGE');
    }
    return {
      images: result.images.map(b64 => Buffer.from(b64, 'base64')),
      model,
    };
  } catch (error) {
    throw safeError(error, signal);
  } finally {
    runtime?.destroy();
  }
}
