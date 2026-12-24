// Development entry: serves the web build and the API on this computer only.
import { createServer } from 'node:http';
import { createReadStream, statSync } from 'node:fs';
import { extname, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';
import { handle, reply } from './app.mjs';

const root=fileURLToPath(new URL('../build/web/',import.meta.url));
const types={'.html':'text/html; charset=utf-8','.js':'text/javascript','.mjs':'text/javascript','.css':'text/css','.json':'application/json','.wasm':'application/wasm','.png':'image/png','.svg':'image/svg+xml','.ttf':'font/ttf','.otf':'font/otf','.woff2':'font/woff2'};
function serve(path,res) {
  const file=resolve(root,path==='/'?'index.html':'.'+path);
  const type=types[extname(file)];
  if (!file.startsWith(root)|| !type || file.includes(sep+'.') || !statSync(file,{throwIfNoEntry:false})?.isFile()) return reply(res,404,{error:'NOT_FOUND'});
  res.setHeader('Content-Type',type);
  res.setHeader('Cache-Control','no-cache');
  createReadStream(file).on('error',()=>res.destroy()).pipe(res);
}
createServer((req,res)=>handle(req,res,serve))
  .listen(7357,'127.0.0.1',()=>console.log('Oakai is available at http://localhost:7357'));
