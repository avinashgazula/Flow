import{o as e}from"./parser-DqrQhi-o.js";import{r as t}from"./hardDemo-C5KU6Em5.js";import{r as n}from"./rank-CgxIxcVt.js";var r=`demo.aiostreams`,i=`demo#mkv`,a={id:475557,daysAgo:40},o=[`https://devstreaming-cdn.apple.com/videos/streaming/examples/img_bipbop_adv_example_fmp4/master.m3u8`,`https://devstreaming-cdn.apple.com/videos/streaming/examples/bipbop_16x9/bipbop_16x9_variant.m3u8`];function s(){let e=`/samples/flow-sample.mkv`;return typeof location>`u`?e:new URL(e,location.href).toString()}var c=e=>String(e).padStart(2,`0`);async function l(l,u,d){if(await new Promise((e,n)=>{let r=setTimeout(e,t()?6e3:450);d?.addEventListener(`abort`,()=>(clearTimeout(r),n(d.reason)),{once:!0})}),l.type===`movie`&&l.tmdbId===a.id)return[];let f=l.type===`show`?`.S${c(l.season??1)}E${c(l.episode??1)}`:``,p=`${l.item.title.replace(/[:'’]/g,``).replace(/\s+/g,`.`)}${f}`,m=[[`🧿 1080p 🎫
WEB-DL
🔊 AAC
📦 3.98 GB
🌎 English`,`${p}.1080p.WEB-DL.AAC.H264.mkv`,0],[`✨ 4K 🎫
WEB-DL
DV HDR10
🔊 DD+ Atmos 5.1
📦 18.2 GB
🌎 English`,`${p}.2160p.WEB-DL.DV.HDR10.DDP5.1.Atmos.HEVC.mkv`,0],[`🧿 1080p 🎫
BluRay
🔊 DTS-HD MA 7.1
📦 12.4 GB
🌎 English • Spanish`,`${p}.1080p.BluRay.DTS-HD.MA.7.1.x264.mkv`,1],[`🧿 720p
WEBRip
🔊 AAC 2.0
📦 1.18 GB
🌎 English • Hindi • Tamil`,`${p}.720p.WEBRip.AAC.2.0.x264.mkv`,1]].map(([t,i,a],s)=>{let c=e(t,i);c.isCached=!0;let l=n({id:`demo#${s}`,origin:`demo`,provider:`AIOStreams`,providerId:r,title:i,url:o[a],container:`m3u8`,filename:i,detail:`AIOStreams\n${t}`,traits:c,bingeGroup:`demo-${s}`},u);return l.unsupported&&s!==2&&delete l.unsupported,l}),h=`🧿 720p
MKV · remuxed in the browser
🔊 DTS • AAC • AC-3
🌎 English • Spanish`;return m.push(n({id:i,origin:`demo`,provider:`AIOStreams`,providerId:r,title:`Marquee.Sample.720p.DTS.AAC.AC3.mkv`,url:s(),container:`mkv`,filename:`Marquee.Sample.720p.DTS.AAC.AC3.mkv`,detail:`AIOStreams\n${h}`,traits:e(h,`Marquee.Sample.720p.mkv`)},u)),m}export{l as n,a as r,r as t};
//# sourceMappingURL=demo-B790E5dL.js.map