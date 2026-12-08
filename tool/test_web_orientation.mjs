// Real OpenPlayX browser UI/assets, with fixture-only mock library endpoints.
// PLAYWRIGHT_MODULE=/path/to/playwright-core/index.mjs node tool/test_web_orientation.mjs FIXTURES OUTPUT
import {createServer} from 'node:http';
import {readFile, writeFile, mkdir} from 'node:fs/promises';
import {resolve, dirname} from 'node:path';
import {fileURLToPath} from 'node:url';
const root=resolve(dirname(fileURLToPath(import.meta.url)),'..');
const fixtures=resolve(process.argv[2]), output=resolve(process.argv[3]);
const cases=JSON.parse(await readFile(resolve(fixtures,'cases.json'),'utf8'));
const assets=await readFile(resolve(root,'../openplayx/lib/capabilities/web_playback/web_playback_assets.dart'),'utf8');
const asset=name=>new RegExp(`const ${name} = r'''([\\s\\S]*?)''';`).exec(assets)?.[1];
const files=new Map(cases.map(c=>['/media/'+c.file,c]));
let current;
const server=createServer(async(req,res)=>{
 try {
  const path=new URL(req.url,'http://localhost').pathname;
  const staticAssets={'/':['text/html',asset('webPlaybackHtml')],'/app.css':['text/css',asset('webPlaybackCss')],'/app.js':['text/javascript',asset('webPlaybackJs')]};
  if(staticAssets[path]){res.writeHead(200,{'Content-Type':staticAssets[path][0]}).end(staticAssets[path][1]);return;}
  if(files.has(path)){
   const data=await readFile(resolve(fixtures,files.get(path).file));
   const range=/^bytes=(\d+)-(\d*)$/.exec(req.headers.range||'');
   res.setHeader('Content-Type','video/mp4');res.setHeader('Accept-Ranges','bytes');
   if(range){const start=+range[1],end=range[2]?Math.min(+range[2],data.length-1):data.length-1;
    res.writeHead(206,{'Content-Range':`bytes ${start}-${end}/${data.length}`,'Content-Length':end-start+1});res.end(data.subarray(start,end+1));
   }else res.writeHead(200,{'Content-Length':data.length}).end(data);
   return;
  }
  let result={};
  if(path==='/api/library') result={items:cases.map(c=>({id:c.id,title:c.id,name:c.file,positionMs:0})),nextOffset:null};
  else if(path==='/api/playback'&&req.method==='POST'){
   const chunks=[];for await(const chunk of req)chunks.push(chunk);
   const id=JSON.parse(Buffer.concat(chunks).toString()).id;
   current=cases.find(c=>c.id===id);if(!current)throw Error('Unknown fixture');
   result={id,title:id,url:'/media/'+current.file,positionMs:0};
  }else if(!path.startsWith('/api/')){res.writeHead(404).end();return;}
  res.writeHead(200,{'Content-Type':'application/json'}).end(JSON.stringify(result));
 }catch(error){res.writeHead(500).end(String(error));}
});
await new Promise(ok=>server.listen(0,'127.0.0.1',ok));
const {chromium}=await import(process.env.PLAYWRIGHT_MODULE||'playwright');
let browser;
const observations=[];
try{
 await mkdir(output,{recursive:true});
 browser=await chromium.launch({headless:true,executablePath:process.env.CHROME_PATH||'/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',args:['--autoplay-policy=no-user-gesture-required']});
 for(const viewport of [{width:1100,height:900},{width:390,height:844}]){
  const page=await browser.newPage({viewport});
  await page.goto(`http://127.0.0.1:${server.address().port}`);
  await page.locator('.media').first().waitFor();
  for(const sample of cases){
   const {bytes,...metadata}=sample;
   const details={...metadata,engine:'browser',viewport};
   try{
    await page.locator('.media').filter({hasText:sample.id}).click();
    const supported=await page.evaluate(id=>!!document.querySelector('video').canPlayType(id==='hdr10'||id==='hlg'?'video/mp4; codecs="hvc1"':'video/mp4; codecs="avc1.42E01E"'),sample.id);
    if(!supported){observations.push({...details,status:'unsupported',reason:'Browser reports no codec support'});continue;}
    await page.waitForFunction(()=>document.querySelector('video').currentTime>.6,{},{timeout:12000});
    await page.evaluate(()=>document.querySelector('video').pause());
    for(const phase of ['paused','after-seek']){
     if(phase==='after-seek')await page.evaluate(()=>new Promise(resolve=>{const v=document.querySelector('video');v.addEventListener('seeked',resolve,{once:true});v.currentTime=1.2;}));
     await page.evaluate(()=>new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve))));
     const screenshot=resolve(output,`${viewport.width}-${sample.id}-${phase}.png`);
     await page.locator('video').screenshot({path:screenshot,animations:'disabled'});
     observations.push({...details,phase,screenshot,status:'captured'});
    }
   }catch(error){observations.push({...details,status:'failed',error:String(error)});}
  }
  await page.close();
 }
 await writeFile(resolve(output,'report.json'),JSON.stringify({platform:'web',browser:await browser.version(),observations},null,2)+'\n');
 console.log(`Captured browser display frames: ${observations.length}; ${output}/report.json`);
}finally{await browser?.close();await new Promise(resolve=>server.close(resolve));}
