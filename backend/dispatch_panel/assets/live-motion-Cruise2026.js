/*! guard-pin panel_live_motion: los conductores del Inicio y del Mapa sobre la calle y al día (dueño 2026-12-14, dibujo https://claude.ai/artifact/3yHLcHAqHwHpN2JNQfxamn) - chunk escrito a mano (CLAUDE.md #30), sin imports: lo cargan home-Cruise2026.js y fleet-map-Cruise2026.js con import() y, si no carga, cada mapa pone su flecha en cada lectura. Cada lectura se pega a la línea del conductor (la ruta de su navegación, #127; si no hay, la sugerida del panel; libre, la calle que el mapa ya dibuja) y la flecha avanza POR la línea a su velocidad: esquinas redondeadas como la app (filletRoute, 12 m, route_fillet.dart), como mucho 3 s por delante de la lectura que toca, nunca hacia atrás. Un solo requestAnimationFrame para todas las flechas, parado con la pestaña oculta o con todos quietos. Solo conductores: nunca la posición de un pasajero (#67). */

// ── Geometry: local metres east/north of a line's first point, exactly as
// the app's FilletedRoute (lib/map/route_fillet.dart) ────────────────────
const D2R=Math.PI/180,KY=110540;
export const REACH_M=12,MIN_TURN_DEG=8,CURVE_STEPS=8,DEDUPE_M=0.5;
// A fix farther than this from the driver's line is him off it: free glide.
export const MAX_LATERAL_M=35;
// A jump this long is a new place, not a drive: the arrow is put there.
export const TELEPORT_M=3000;
// Under this speed he is parked: the GPS wander never moves the arrow.
export const PARKED_MPS=1;
// The guess runs one for one up to the next expected fix, then eases to a
// stop at most this many seconds past it.
export const LEAD_PAST_S=3;
// Catching up never runs faster than this many times his speed (+ floor).
export const CATCH_UP=1.4;
const CATCH_UP_FLOOR=1.5;
const SPRING_W=4;                // critically damped, rad/s
const SNAP_ALONG_M=150;          // farther than this along the line: placed
const POS_SIGMA=4,SPEED_SIGMA=0.6,DERIVED_SPEED_SIGMA=1.6,ACCEL_SIGMA=3;
const CORR_EASE_S=0.6,HEAD_EASE_S=0.15,OFFSET_EASE_S=0.45;
const GLIDE_W=2.2;
const PARKED_HOLD_M=15;          // parked: a move under this is GPS wander
const DERIVED_STILL_M=8;         // no speed reading: closer than this = still
// Free drivers ride the streets the map already draws (as his app, #50).
export const STREET_SNAP_M=20,STREET_MEET_M=30;
const STREET_MIN_ZOOM=13,JOIN_M=4,JOIN_TURN_DEG=60,STREET_AHEAD_M=400,STREET_MAX_JOINS=6;
export const CAR_CLASSES=new Set(["motorway","motorway_link","trunk","trunk_link","primary","primary_link","secondary","secondary_link","tertiary","tertiary_link","street","street_limited","service"]);

const okNum=v=>typeof v==="number"&&Number.isFinite(v);
function cleanLL(coords){const out=[];if(!Array.isArray(coords))return out;for(const c of coords){if(!Array.isArray(c)||c.length<2)continue;const lng=+c[0],lat=+c[1];if(Number.isFinite(lng)&&Number.isFinite(lat)&&Math.abs(lat)<=90&&Math.abs(lng)<=180)out.push([lng,lat])}return out}
function angDiff(a,b){const d=Math.abs(((a-b)%360+360)%360);return d>180?360-d:d}
function brgXY(dx,dy){return(Math.atan2(dx,dy)/D2R+360)%360}
export function metersLL(a,b){const r=6371000,dLat=(b[1]-a[1])*D2R,dLng=(b[0]-a[0])*D2R;const h=Math.sin(dLat/2)**2+Math.cos(a[1]*D2R)*Math.cos(b[1]*D2R)*Math.sin(dLng/2)**2;return 2*r*Math.asin(Math.min(1,Math.sqrt(h)))}

// A line as a path: rounded corners (a quadratic curve from d before each
// corner turning MIN_TURN_DEG or more to d after it, the corner its control
// point, d = min(reach, half of each segment beside it)) and arc lengths.
export function pathOf(coords,reachM=REACH_M,minTurnDeg=MIN_TURN_DEG){
 const c=cleanLL(coords);if(c.length<2)return null;
 const lng0=c[0][0],lat0=c[0][1],kx=111320*Math.cos(lat0*D2R);
 const xs=[],ys=[];
 for(const p of c){const x=(p[0]-lng0)*kx,y=(p[1]-lat0)*KY;const n=xs.length;if(n&&Math.hypot(x-xs[n-1],y-ys[n-1])<DEDUPE_M)continue;xs.push(x);ys.push(y)}
 if(xs.length<2)return null;
 let ox=xs,oy=ys;
 if(reachM>0&&xs.length>2){ox=[xs[0]];oy=[ys[0]];
  for(let i=1;i+1<xs.length;i++){
   const ax=xs[i]-xs[i-1],ay=ys[i]-ys[i-1],bx=xs[i+1]-xs[i],by=ys[i+1]-ys[i];
   const la=Math.hypot(ax,ay),lb=Math.hypot(bx,by);
   const cos=Math.max(-1,Math.min(1,(ax*bx+ay*by)/(la*lb)));
   if(Math.acos(cos)/D2R<minTurnDeg){ox.push(xs[i]);oy.push(ys[i]);continue}
   const d=Math.min(reachM,Math.min(la,lb)/2);
   const p0x=xs[i]-ax/la*d,p0y=ys[i]-ay/la*d,p2x=xs[i]+bx/lb*d,p2y=ys[i]+by/lb*d;
   for(let k=0;k<=CURVE_STEPS;k++){const t=k/CURVE_STEPS,m=1-t;ox.push(m*m*p0x+2*m*t*xs[i]+t*t*p2x);oy.push(m*m*p0y+2*m*t*ys[i]+t*t*p2y)}}
  ox.push(xs[xs.length-1]);oy.push(ys[ys.length-1])}
 const s=[0];for(let i=1;i<ox.length;i++)s.push(s[i-1]+Math.hypot(ox[i]-ox[i-1],oy[i]-oy[i-1]));
 return{lng0,lat0,kx,xs:ox,ys:oy,s,len:s[s.length-1]};
}
// The rounded line as [lng,lat] coordinates.
export function coordsOf(P){if(!P)return[];const out=new Array(P.xs.length);for(let i=0;i<P.xs.length;i++)out[i]=[P.lng0+P.xs[i]/P.kx,P.lat0+P.ys[i]/KY];return out}
export function filletRoute(coords,reachM=REACH_M,minTurnDeg=MIN_TURN_DEG){return coordsOf(pathOf(coords,reachM,minTurnDeg))}
export function toXY(P,lng,lat){return[(lng-P.lng0)*P.kx,(lat-P.lat0)*KY]}
export function toLL(P,x,y){return[P.lng0+x/P.kx,P.lat0+y/KY]}
function segAt(P,s){const S=P.s;if(s<=0)return 0;if(s>=P.len)return S.length-2;let lo=0,hi=S.length-1;while(lo<hi-1){const mid=(lo+hi)>>1;if(S[mid]<=s)lo=mid;else hi=mid}return lo}
export function xyAt(P,s){if(s<=0)return[P.xs[0],P.ys[0]];const n=P.xs.length;if(s>=P.len)return[P.xs[n-1],P.ys[n-1]];const i=segAt(P,s),seg=P.s[i+1]-P.s[i],t=seg>0?(s-P.s[i])/seg:0;return[P.xs[i]+(P.xs[i+1]-P.xs[i])*t,P.ys[i]+(P.ys[i+1]-P.ys[i])*t]}
export function pointAt(P,s){const q=xyAt(P,s);return toLL(P,q[0],q[1])}
// The line's direction at s: the chord over ±3 m (continuous through the
// rounded corners), degrees clockwise from north.
export function headingAt(P,s){const a=xyAt(P,Math.max(0,s-3)),b=xyAt(P,Math.min(P.len,s+3));return brgXY(b[0]-a[0],b[1]-a[1])}
// Nearest point of the line: metres along it (s), metres off it (d), segment (i).
export function projectXY(P,x,y,from=0,to=Infinity){
 const n=P.xs.length;from=Math.max(0,Math.min(n-2,from|0));to=Math.max(from+1,Math.min(n-1,to===Infinity?n-1:to|0));
 let best=Infinity,bs=0,bi=from;
 for(let i=from;i<to;i++){const ax=P.xs[i],ay=P.ys[i],dx=P.xs[i+1]-ax,dy=P.ys[i+1]-ay;const l2=dx*dx+dy*dy;let t=l2>0?((x-ax)*dx+(y-ay)*dy)/l2:0;t=t<0?0:t>1?1:t;const px=ax+dx*t-x,py=ay+dy*t-y,d=px*px+py*py;if(d<best){best=d;bi=i;bs=P.s[i]+(P.s[i+1]-P.s[i])*t}}
 return{s:bs,d:Math.sqrt(best),i:bi};
}
export function projectLL(P,lng,lat,hint){const q=toXY(P,lng,lat);if(hint!=null){const w=projectXY(P,q[0],q[1],hint-8,hint+120);if(w.d<=MAX_LATERAL_M)return w}return projectXY(P,q[0],q[1])}
// The line from s to its end, as coordinates (what is left to drive).
export function sliceFrom(P,s0){const out=[pointAt(P,s0)];const n=P.xs.length;for(let i=segAt(P,s0)+1;i<n;i++){if(P.s[i]<=s0)continue;out.push(toLL(P,P.xs[i],P.ys[i]))}if(out.length<2)out.push(toLL(P,P.xs[n-1],P.ys[n-1]));return out}
function sliceBetween(P,a,b){const out=[pointAt(P,a)];for(let i=segAt(P,a)+1;i<P.xs.length&&P.s[i]<b;i++){if(P.s[i]>a)out.push(toLL(P,P.xs[i],P.ys[i]))}out.push(pointAt(P,b));return out}

// ── The follower: a driver's progress along ONE line (a port of the app's
// RouteFollower, CLAUDE.md #63/#114): each fix is projected onto the line
// and filtered with his phone's speed; the aim is where he is NOW (fix +
// speed × age, the age capped at the fix interval + LEAD_PAST_S); the
// arrow follows the aim on a critically damped spring, never backwards,
// catching up at most CATCH_UP × his speed. Times are epoch milliseconds. ─
export class LineFollower{
 constructor(P=null,key=null){this.P=P;this.key=key;this.interval=5;this.offsets=[];this.clear()}
 clear(){this.shown=null;this.u=0;this.filt=false;this.fs=0;this.fv=0;this.p00=0;this.p01=0;this.p11=0;this.fixAt=null;this.arrived=null;this.fixTs=null;this.corr=0;this.corrAt=null;this.hint=0;this.bearing=null}
 setPath(P,key){this.P=P;this.key=key;this.clear()}
 get active(){return!!this.P&&this.shown!=null&&this.filt}
 get position(){return this.P&&this.shown!=null?pointAt(this.P,this.shown):null}
 // Takes over from where the arrow is drawn (s along this line).
 start(s,u){if(!this.P)return;this.shown=Math.max(0,Math.min(this.P.len,s));this.u=Math.max(0,u||0);this.bearing=headingAt(this.P,this.shown)}
 // Carries a filter over from another line (the same fix, re-projected).
 seed(s,v,fixAt,arrived,ts){this.fs=s;this.fv=Math.max(0,v||0);this.p00=POS_SIGMA*POS_SIGMA;this.p01=0;this.p11=SPEED_SIGMA*SPEED_SIGMA;this.filt=true;this.fixAt=fixAt;this.arrived=arrived;this.fixTs=ts;this.corr=0;this.corrAt=null}
 // Stops where it is drawn (a fix behind the arrow: he slowed down).
 halt(nowMs){if(!this.active)return;this.fs=this.shown;this.fv=0;this.p01=0;this.p11=SPEED_SIGMA*SPEED_SIGMA;this.fixAt=nowMs;this.arrived=nowMs;this.corr=0;this.corrAt=null}
 _upd(innov,r,onPos){const hp0=onPos?this.p00:this.p01,hp1=onPos?this.p01:this.p11,sv=(onPos?this.p00:this.p11)+r;const k0=hp0/sv,k1=hp1/sv;this.fs+=k0*innov;this.fv+=k1*innov;const p00=this.p00-k0*hp0,p01=this.p01-k0*hp1,p11=this.p11-k1*hp1;this.p00=p00;this.p01=p01;this.p11=p11}
 // One fix. Returns how far it is off the line (metres); farther than
 // MAX_LATERAL_M changes nothing (the caller glides instead).
 onFix(lng,lat,{speed=null,derived=false,tsMs=null,nowMs,drawnS=null,fresh=false}={}){
  if(!this.P)return Infinity;
  const pr=projectLL(this.P,lng,lat,this.hint);if(pr.d>MAX_LATERAL_M)return pr.d;this.hint=pr.i;
  const s=pr.s,ts=okNum(tsMs)&&tsMs>0?tsMs:null;
  if(!fresh&&ts!=null&&this.fixTs!=null&&ts<=this.fixTs)return pr.d;   // older than the last one
  // When it was captured, on our clock: arrival minus capture is the two
  // clocks' gap plus the network; its smallest recent value is the gap.
  let cap=nowMs;
  if(ts!=null){this.offsets.push(nowMs-ts);if(this.offsets.length>12)this.offsets.shift();const floor=Math.min(...this.offsets);cap=Math.min(nowMs,ts+floor-150)}
  const rep=okNum(speed)&&speed>=0?speed:null;
  const before=this.filt&&this.fixAt!=null&&!fresh?this.aim(nowMs):null;
  if(!this.filt||fresh){this.fs=s;this.fv=rep??0;this.p00=POS_SIGMA*POS_SIGMA;this.p01=0;this.p11=rep!=null?SPEED_SIGMA*SPEED_SIGMA:25;this.filt=true}
  else{
   const dt=Math.max(0,Math.min(10,(ts!=null&&this.fixTs!=null?(ts-this.fixTs):(cap-(this.fixAt??cap)))/1000));
   const q=ACCEL_SIGMA*ACCEL_SIGMA;
   this.fs+=this.fv*dt;this.p00+=dt*(2*this.p01+dt*this.p11)+q*dt**4/4;this.p01+=dt*this.p11+q*dt**3/2;this.p11+=q*dt*dt;
   // Parked: neither the GPS wander nor a stray reading moves him (he only
   // ever steps forward, so either would ratchet him along the kerb).
   if(rep!=null&&rep<PARKED_MPS&&Math.abs(s-this.fs)<=PARKED_HOLD_M){this.fs-=this.fv*dt;this.fv=0;this.p01=0;this.p11=SPEED_SIGMA*SPEED_SIGMA}
   else{this._upd(s-this.fs,POS_SIGMA*POS_SIGMA,true);if(rep!=null)this._upd(rep-this.fv,(derived?DERIVED_SPEED_SIGMA:SPEED_SIGMA)**2,false)}
  }
  if(this.fv<0)this.fv=0;if(rep!=null&&rep<PARKED_MPS)this.fv=0;
  this.fixAt=cap;this.arrived=nowMs;this.fixTs=ts;
  // Keep the aim where it was this instant and ease the difference out.
  this.corr=0;const after=this.aim(nowMs);
  this.corr=before==null||Math.abs(before-after)>SNAP_ALONG_M/3?0:before-after;this.corrAt=nowMs;
  if(this.shown==null){let st=after;if(drawnS!=null&&Math.abs(after-drawnS)<=SNAP_ALONG_M)st=drawnS;this.start(st,this.fv)}
  return pr.d;
 }
 // Seconds of driving the guess adds to the last fix: one for one up to
 // the expected next fix, then easing to a stop LEAD_PAST_S later.
 lead(nowMs){if(this.fixAt==null)return 0;const age=Math.max(0,(nowMs-this.fixAt)/1000),I=Math.max(0.5,this.interval);return age<=I?age:I+LEAD_PAST_S*(1-Math.exp(-(age-I)/LEAD_PAST_S))}
 aimSpeed(nowMs){if(this.fixAt==null)return 0;const age=Math.max(0,(nowMs-this.fixAt)/1000),I=Math.max(0.5,this.interval);return this.fv*(age<=I?1:Math.exp(-(age-I)/LEAD_PAST_S))}
 aim(nowMs){if(!this.filt||this.fixAt==null)return this.shown??0;let a=this.fs+this.fv*this.lead(nowMs);if(this.corrAt!=null&&this.corr!==0)a+=this.corr*Math.exp(-Math.max(0,(nowMs-this.corrAt)/1000)/CORR_EASE_S);return Math.max(0,Math.min(this.P.len,a))}
 // One frame. True while it still moves.
 tick(dt,nowMs){
  const sh=this.shown;if(!this.active||!(dt>0))return false;
  const aim=this.aim(nowMs),gap=aim-sh,av=this.aimSpeed(nowMs);let next;
  if(Math.abs(gap)>SNAP_ALONG_M&&gap>0){next=aim;this.u=av}
  else{let s=sh,u=this.u,left=dt;const cap=av*CATCH_UP+CATCH_UP_FLOOR;
   while(left>0){const h=Math.min(left,1/120);const acc=SPRING_W*SPRING_W*(aim-s)+2*SPRING_W*(av-u);u=Math.max(0,Math.min(cap,u+acc*h));s+=u*h;left-=h}
   this.u=u;next=Math.max(s,sh)}
  this.shown=Math.max(0,Math.min(this.P.len,next));
  if(this.u>0.2||this.bearing==null){const t=headingAt(this.P,this.shown);if(this.bearing==null)this.bearing=t;else{let d=((t-this.bearing)%360+540)%360-180;this.bearing=((this.bearing+d*(1-Math.exp(-dt/HEAD_EASE_S)))%360+360)%360}}
  return this.u>0.02||Math.abs(aim-this.shown)>0.05||av>0.02;
 }
}

// ── Streets the map draws: features near a fix → drivable lines ─────────
export function streetLines(features){
 const out=[];
 for(const f of features||[]){const p=f&&f.properties;if(!p||!CAR_CLASSES.has(String(p.class||"")))continue;const g=f.geometry;if(!g)continue;
  const parts=g.type==="LineString"?[g.coordinates]:g.type==="MultiLineString"?g.coordinates:[];
  for(const part of parts){const c=cleanLL(part);if(c.length>=2)out.push(c)}}
 return out;
}
function frameAt(lng0,lat0){return{lng0,lat0,kx:111320*Math.cos(lat0*D2R)}}
function fx(F,c){return[(c[0]-F.lng0)*F.kx,(c[1]-F.lat0)*KY]}
function segDist(px,py,ax,ay,bx,by){const dx=bx-ax,dy=by-ay,l2=dx*dx+dy*dy;let t=l2>0?((px-ax)*dx+(py-ay)*dy)/l2:0;t=t<0?0:t>1?1:t;const x=ax+dx*t,y=ay+dy*t;return{d:Math.hypot(px-x,py-y),t,x,y}}
// Joins the line that carries on from `end` (within JOIN_M, turning at most
// JOIN_TURN_DEG): a way split at a crossing, the same road cut at a tile edge.
function carryOn(lines,used,F,end,inBrg){
 let best=null,bestDev=JOIN_TURN_DEG+1e-9;
 for(let k=0;k<lines.length;k++){if(used.has(k))continue;const L=lines[k];
  for(const fwd of[true,false]){const a=fwd?L[0]:L[L.length-1],b=fwd?L[1]:L[L.length-2];const pa=fx(F,a);if(Math.hypot(pa[0]-end[0],pa[1]-end[1])>JOIN_M)continue;const pb=fx(F,b);const dev=angDiff(inBrg,brgXY(pb[0]-pa[0],pb[1]-pa[1]));if(dev<bestDev){bestDev=dev;best={k,coords:fwd?L:L.slice().reverse()}}}}
 return best;
}
// The street under a fix: the nearest drivable segment within STREET_SNAP_M
// (a cross street is penalised when he is moving the other way), carried on
// through its joins both ways. {coords, s, d} or null.
export function streetAt(lines,lng,lat,headingDeg=null){
 if(!lines||!lines.length)return null;
 const F=frameAt(lng,lat);let best=null;
 for(let k=0;k<lines.length;k++){const L=lines[k];let prev=fx(F,L[0]);
  for(let i=1;i<L.length;i++){const cur=fx(F,L[i]);const r=segDist(0,0,prev[0],prev[1],cur[0],cur[1]);
   if(r.d<=STREET_SNAP_M){let score=r.d;if(headingDeg!=null){const b=brgXY(cur[0]-prev[0],cur[1]-prev[1]);if(Math.min(angDiff(b,headingDeg),angDiff((b+180)%360,headingDeg))>60)score+=15}
    if(!best||score<best.score)best={score,d:r.d,k,i}}
   prev=cur}}
 if(!best)return null;
 const used=new Set([best.k]);let chain=lines[best.k].slice();
 for(const dir of["ahead","back"]){let joins=0;
  while(joins++<STREET_MAX_JOINS){const n=chain.length;const e=fx(F,dir==="ahead"?chain[n-1]:chain[0]),p=fx(F,dir==="ahead"?chain[n-2]:chain[1]);const nx=carryOn(lines,used,F,e,brgXY(e[0]-p[0],e[1]-p[1]));if(!nx)break;used.add(nx.k);
   chain=dir==="ahead"?chain.concat(nx.coords.slice(1)):nx.coords.slice(1).reverse().concat(chain)}}
 const P=pathOf(chain,0);if(!P)return null;const pr=projectLL(P,lng,lat);
 return{coords:chain,P,s:pr.s,d:pr.d};
}
// The nearest pair of points of two lines (both in P's frame): where he can
// go from one street onto the other. {sa, sb, d} or null when farther than maxM.
export function meetingPoint(A,B,maxM=STREET_MEET_M,fromSa=0){
 let best=null;const bx=[],by=[];for(let j=0;j<B.xs.length;j++){const ll=toLL(B,B.xs[j],B.ys[j]);const q=toXY(A,ll[0],ll[1]);bx.push(q[0]);by.push(q[1])}
 for(let i=0;i+1<A.xs.length;i++){if(A.s[i+1]<fromSa)continue;const ax=A.xs[i],ay=A.ys[i],ax2=A.xs[i+1],ay2=A.ys[i+1];
  for(let j=0;j+1<bx.length;j++){const cx=bx[j],cy=by[j],cx2=bx[j+1],cy2=by[j+1];
   // A crossing first, then the four end-to-segment distances.
   const rx=ax2-ax,ry=ay2-ay,qx=cx2-cx,qy=cy2-cy,den=rx*qy-ry*qx;let cand=null;
   if(Math.abs(den)>1e-9){const t=((cx-ax)*qy-(cy-ay)*qx)/den,u=((cx-ax)*ry-(cy-ay)*rx)/den;if(t>=0&&t<=1&&u>=0&&u<=1)cand={d:0,ta:t,tb:u}}
   if(!cand){const o=[];let r=segDist(ax,ay,cx,cy,cx2,cy2);o.push({d:r.d,ta:0,tb:r.t});r=segDist(ax2,ay2,cx,cy,cx2,cy2);o.push({d:r.d,ta:1,tb:r.t});r=segDist(cx,cy,ax,ay,ax2,ay2);o.push({d:r.d,ta:r.t,tb:0});r=segDist(cx2,cy2,ax,ay,ax2,ay2);o.push({d:r.d,ta:r.t,tb:1});cand=o.reduce((m,x)=>x.d<m.d?x:m)}
   if(cand.d<=maxM&&(!best||cand.d<best.d-1e-6)){const sa=A.s[i]+(A.s[i+1]-A.s[i])*cand.ta;if(sa>=fromSa)best={d:cand.d,sa,sb:B.s[j]+(B.s[j+1]-B.s[j])*cand.tb}}}}
 return best;
}
function reversedPath(P){return pathOf(sliceFrom(P,0).reverse(),0)}
// The way a free driver goes from where his arrow is to his new fix, by the
// streets: along the street he was on (same street), or along it to where it
// meets his new street and on along that one; else straight to the snapped
// fix. Then on along his street past the fix (for the guess).
// prev: {P (oriented the way he drives)} | null. Returns {coords, street} or null.
export function streetPlan(prev,drawn,hit,{headingDeg=null,moving=false}={}){
 if(!hit)return null;
 const fixLL=pointAt(hit.P,hit.s);
 const orient=(P,s,fromLL)=>{ // the street oriented the way he goes, and where the fix sits on it
  let fwd=true;
  if(moving&&headingDeg!=null)fwd=angDiff(headingAt(P,s),headingDeg)<=90;
  else if(fromLL){const f=projectLL(P,fromLL[0],fromLL[1]);if(Math.abs(f.s-s)>2)fwd=s>=f.s}
  if(fwd)return{P,s};const R=reversedPath(P);return R?{P:R,s:R.len-s}:{P,s}};
 if(prev&&prev.P){
  const pd=projectLL(prev.P,drawn[0],drawn[1]);
  const pc=projectLL(prev.P,fixLL[0],fixLL[1]);
  if(pc.d<=STREET_SNAP_M&&pc.d<=hit.d+3&&pd.d<=MAX_LATERAL_M){
   // Same street: on along it; a fix behind the arrow is him slower than
   // the guess (it waits, never backwards) unless he turned around.
   if(pc.s>=pd.s-2)return{coords:[drawn,...sliceFrom(prev.P,pd.s)],street:{P:prev.P}};
   if(moving&&headingDeg!=null&&angDiff(headingAt(prev.P,pc.s),headingDeg)>120){const R=reversedPath(prev.P);if(R)return{coords:[drawn,...sliceFrom(R,R.len-pd.s)],street:{P:R}}}
   return{hold:true,street:{P:prev.P}};
  }
  if(pd.d<=MAX_LATERAL_M){
   const m=meetingPoint(prev.P,hit.P,STREET_MEET_M,Math.max(0,pd.s-5));
   if(m){const B=orient(hit.P,hit.s,pointAt(hit.P,m.sb));const sb=B.P===hit.P?m.sb:B.P.len-m.sb;
    const coords=[drawn,...sliceBetween(prev.P,pd.s,Math.max(pd.s,m.sa)),...sliceFrom(B.P,Math.min(sb,B.P.len))];
    return{coords,street:{P:B.P}}}
  }
 }
 const B=orient(hit.P,hit.s,drawn);
 return{coords:[drawn,...sliceFrom(B.P,B.s)],street:{P:B.P}};
}

// ── The engine: every arrow of one map ──────────────────────────────────
const nowMs=()=>(typeof performance!=="undefined"&&performance.timeOrigin?performance.timeOrigin+performance.now():Date.now());
function warn(...a){try{console.warn("[LiveMotion]",...a)}catch{}}

class Driver{
 constructor(id,marker,rotEl,ll){this.id=id;this.marker=marker;this.rotEl=rotEl;this.base=ll;this.off=[0,0];this.drawn=ll;this.setLL=null;this.rot=null;this.heading=null;
  this.f=new LineFollower();this.mode="free";this.line=null;this.street=null;this.glide={vx:0,vy:0,aim:null,aimV:[0,0],at:0,v:0};
  this.fix=null;this.interval=5;this.lastArrive=null;this.lineD=Infinity;this.n=0}
 shown(){return[this.base[0]+this.off[0]/(111320*Math.cos(this.base[1]*D2R)),this.base[1]+this.off[1]/KY]}
}

// opts: {roadLayer (RegExp), onProgress () => void (at most every 250 ms while arrows move)}
export function createLiveMotion(map,opts={}){
 const drivers=new Map();const roadRe=opts.roadLayer||/^(road|bridge|tunnel)/;let roadIds=null;
 let raf=0,last=0,progressAt=0,dead=false,moved=false;const onProgress=typeof opts.onProgress==="function"?opts.onProgress:null;
 const roads=()=>{if(roadIds)return roadIds;try{roadIds=((map.getStyle()||{}).layers||[]).filter(l=>l.type==="line"&&roadRe.test(l.id)).map(l=>l.id)}catch(e){warn("road layers unavailable",e);roadIds=[]}return roadIds};
 const wake=()=>{if(dead||raf||typeof document!=="undefined"&&document.visibilityState!=="visible")return;raf=requestAnimationFrame(frame)};
 const onVis=()=>{if(document.visibilityState==="visible"){last=0;wake()}else if(raf){cancelAnimationFrame(raf);raf=0}};
 const onMove=()=>wake();
 if(typeof document!=="undefined")document.addEventListener("visibilitychange",onVis);
 try{map.on("move",onMove)}catch{}

 // Roads drawn around a fix: one query per fix, never per frame.
 function roadsAround(lng,lat){
  try{if(map.getZoom()<STREET_MIN_ZOOM)return null;const ids=roads();if(!ids.length)return null;
   const p=map.project([lng,lat]),c=map.getContainer();const w=c.clientWidth,h=c.clientHeight;if(p.x<0||p.y<0||p.x>w||p.y>h)return null;
   const mpp=78271.517*Math.cos(lat*D2R)/2**map.getZoom(),r=Math.max(6,(STREET_SNAP_M+5)/mpp);
   return streetLines(map.queryRenderedFeatures([[p.x-r,p.y-r],[p.x+r,p.y+r]],{layers:ids}))}
  catch(e){warn("street query failed",e&&e.message||e);return null}
 }
 // A discontinuity of the drawn arrow (mode change, new line) becomes an
 // offset that fades in OFFSET_EASE_S: it slides, never jumps (but a jump
 // over TELEPORT_M is a new place, put there at once).
 function rebase(d,ll){const s=d.shown();const far=metersLL(s,ll);if(far>TELEPORT_M){d.base=ll;d.off=[0,0];return}const kx=111320*Math.cos(ll[1]*D2R);d.off=[(s[0]-ll[0])*kx,(s[1]-ll[1])*KY];d.base=ll}
 const speedNow=d=>d.mode==="free"?Math.hypot(d.glide.vx,d.glide.vy):(d.f.u||0);
 function goFree(d){
  if(d.mode!=="free"){const u=d.f.u||0,b=d.f.bearing;d.glide.vx=b!=null?u*Math.sin(b*D2R):0;d.glide.vy=b!=null?u*Math.cos(b*D2R):0}
  d.mode="free";d.f.setPath(null,null);
  const fx0=d.fix;if(fx0){const g=d.glide;g.aim=fx0.ll;g.at=fx0.at;g.v=fx0.moving?fx0.v:0;g.aimV=fx0.moving&&fx0.hd!=null?[fx0.v*Math.sin(fx0.hd*D2R),fx0.v*Math.cos(fx0.hd*D2R)]:[0,0]}
 }
 // The driver's line changed: keep going from where he is drawn.
 function adoptLine(d){
  const L=d.line;if(!L||!L.P){if(d.mode!=="free")goFree(d);return}
  const drawn=d.shown(),u0=speedNow(d);
  const pd=projectLL(L.P,drawn[0],drawn[1]);
  const fx0=d.fix?projectLL(L.P,d.fix.ll[0],d.fix.ll[1]):null;d.lineD=fx0?fx0.d:Infinity;
  if(pd.d<=MAX_LATERAL_M&&fx0&&fx0.d<=MAX_LATERAL_M){d.f.setPath(L.P,L.key);d.f.interval=d.interval;d.f.seed(fx0.s,d.fix.v??0,d.fix.cap,d.fix.at,d.fix.ts);d.f.start(pd.s,u0);d.mode="line";rebase(d,d.f.position)}
  else if(d.mode!=="free")goFree(d);
 }
 function onFix(d,ll,speed,heading,tsMs,poll){
  const t=nowMs();
  if(!poll&&okNum(tsMs)&&d.fix&&okNum(d.fix.ts)&&tsMs<=d.fix.ts)return;   // the relay and the heartbeat can cross
  if(d.lastArrive!=null){const gap=(t-d.lastArrive)/1000;if(gap>0.3&&gap<20)d.interval=Math.max(0.8,Math.min(10,d.interval*0.6+gap*0.4))}
  d.lastArrive=t;
  // His speed: the phone's reading, else from the last fix (a still car
  // reads 0: closer than the GPS wander).
  let v=okNum(speed)&&speed>=0?speed:null,derived=false;
  if(v==null&&d.fix){const dt=okNum(tsMs)&&okNum(d.fix.ts)?(tsMs-d.fix.ts)/1000:(t-d.fix.at)/1000;if(dt>=0.8){const m=metersLL(d.fix.ll,ll);v=m<DERIVED_STILL_M?0:Math.min(70,m/dt);derived=true}}
  const moving=v!=null&&v>=PARKED_MPS;
  let hd=okNum(heading)&&moving?((heading%360)+360)%360:null;if(hd==null&&d.fix&&metersLL(d.fix.ll,ll)>DERIVED_STILL_M)hd=(()=>{const F=frameAt(d.fix.ll[0],d.fix.ll[1]),q=fx(F,ll);return brgXY(q[0],q[1])})();
  const far=metersLL(d.shown(),ll)>TELEPORT_M;
  d.fix={ll,v,ts:okNum(tsMs)?tsMs:null,at:t,cap:t,hd,moving};d.n++;
  if(far){d.base=ll;d.off=[0,0];d.f.setPath(null,null);d.mode="free";d.glide={vx:0,vy:0,aim:ll,aimV:[0,0],at:t,v:0};d.street=null;if(d.line)adoptLine(d);d.heading=hd??d.heading;wake();return}
  d.f.interval=d.interval;
  // 1) His line (the trip's nav route, else the panel's suggestion).
  if(d.line&&d.line.P){
   if(d.mode!=="line"||d.f.P!==d.line.P){
    const drawn=d.shown(),u0=speedNow(d);const pd=projectLL(d.line.P,drawn[0],drawn[1]);const pf=projectLL(d.line.P,ll[0],ll[1]);d.lineD=pf.d;
    if(pf.d<=MAX_LATERAL_M){d.f.setPath(d.line.P,d.line.key);d.f.interval=d.interval;
     d.f.onFix(ll[0],ll[1],{speed:v,derived,tsMs,nowMs:t,drawnS:pd.d<=MAX_LATERAL_M?pd.s:null,fresh:true});d.f.u=u0;d.mode="line";rebase(d,d.f.position)}
    else if(d.mode!=="free")goFree(d)}
   else{const r=d.f.onFix(ll[0],ll[1],{speed:v,derived,tsMs,nowMs:t});d.lineD=r;if(r>MAX_LATERAL_M)goFree(d)}
   if(d.mode==="line"){d.fix.cap=d.f.fixAt??t;wake();return}
  }
  // 2) No line: the street under him, as the map draws it.
  else{
   const lines=roadsAround(ll[0],ll[1]);const hit=lines?streetAt(lines,ll[0],ll[1],hd):null;
   if(hit){
    // Same street, still on the way the arrow rides: a plain fix.
    if(d.mode==="street"&&d.f.P){const pc=projectLL(d.f.P,ll[0],ll[1],d.f.hint);
     if(pc.d<=STREET_SNAP_M&&pc.d<=hit.d+3&&pc.s<d.f.P.len-1){d.f.interval=d.interval;d.f.onFix(ll[0],ll[1],{speed:v,derived,tsMs,nowMs:t});d.fix.cap=d.f.fixAt??t;wake();return}}
    const drawn=d.shown(),u0=speedNow(d);const plan=streetPlan(d.street,drawn,hit,{headingDeg:hd,moving});
    if(plan&&plan.hold&&d.mode==="street"&&d.f.active){d.f.halt(t);wake();return}
    const P=plan&&plan.coords?pathOf(plan.coords):null;
    if(P){const pr=projectLL(P,ll[0],ll[1]);
     if(pr.d<=MAX_LATERAL_M){d.f.setPath(P,`street:${d.id}:${d.n}`);d.f.interval=d.interval;
      d.f.onFix(ll[0],ll[1],{speed:v,derived,tsMs,nowMs:t,drawnS:0,fresh:true});d.f.start(0,u0);d.fix.cap=d.f.fixAt??t;d.street=plan.street;d.mode="street";rebase(d,d.f.position);wake();return}}}
   d.street=null;
  }
  // 3) Free glide toward where he is now.
  if(d.mode!=="free")goFree(d);
  d.glide.aim=ll;d.glide.at=t;d.glide.v=moving?v:0;
  d.glide.aimV=moving&&hd!=null?[v*Math.sin(hd*D2R),v*Math.cos(hd*D2R)]:[0,0];
  if(hd!=null&&moving)d.heading=hd;
  wake();
 }
 function stepFree(d,dt,t){
  const g=d.glide;if(!g.aim)return false;const s=d.shown(),kx=111320*Math.cos(s[1]*D2R);
  const age=Math.max(0,(t-g.at)/1000),I=Math.max(0.5,d.interval);const lead=age<=I?age:I+LEAD_PAST_S*(1-Math.exp(-(age-I)/LEAD_PAST_S));const grow=age<=I?1:Math.exp(-(age-I)/LEAD_PAST_S);
  const ax=(g.aim[0]-d.base[0])*kx+g.aimV[0]*lead-d.off[0],ay=(g.aim[1]-d.base[1])*KY+g.aimV[1]*lead-d.off[1];
  // ax/ay: metres from the drawn point to the aim.
  const avx=g.aimV[0]*grow,avy=g.aimV[1]*grow;const cap=g.v*CATCH_UP+3;let x=0,y=0,vx=g.vx,vy=g.vy,left=dt;
  while(left>0){const h=Math.min(left,1/120);vx+=(GLIDE_W*GLIDE_W*(ax-x)+2*GLIDE_W*(avx-vx))*h;vy+=(GLIDE_W*GLIDE_W*(ay-y)+2*GLIDE_W*(avy-vy))*h;const sp=Math.hypot(vx,vy);if(sp>cap){vx*=cap/sp;vy*=cap/sp}x+=vx*h;y+=vy*h;left-=h}
  g.vx=vx;g.vy=vy;
  const ll=[s[0]+x/kx,s[1]+y/KY];d.base=ll;d.off=[0,0];
  const sp=Math.hypot(vx,vy);if(sp>1&&!(d.fix&&d.fix.hd!=null&&d.fix.moving))d.heading=brgXY(vx,vy);
  return sp>0.02||Math.hypot(ax-x,ay-y)>0.05;
 }
 function step(d,dt,t){
  let busy=false;
  if(d.mode==="line"||d.mode==="street"){busy=d.f.tick(dt,t);const p=d.f.position;
   if(p){// A placement far along the line (a long silence) slides there, never jumps.
    const jump=metersLL(d.base,p);if(jump>Math.max(10,(d.f.u+5)*dt*3)&&jump<=TELEPORT_M)rebase(d,p);else d.base=p}
   if(d.f.bearing!=null&&(d.f.u>0.2||d.heading==null))d.heading=d.f.bearing}
  else busy=stepFree(d,dt,t);
  if(d.off[0]||d.off[1]){const k=Math.exp(-dt/OFFSET_EASE_S);d.off=[d.off[0]*k,d.off[1]*k];if(Math.hypot(d.off[0],d.off[1])<0.05)d.off=[0,0];else busy=true}
  return busy;
 }
 function draw(d,b){
  const ll=d.shown();d.drawn=ll;
  if(b&&(ll[0]<b[0]||ll[0]>b[2]||ll[1]<b[1]||ll[1]>b[3]))return;   // off-screen: untouched
  if(!d.setLL||Math.abs(d.setLL[0]-ll[0])>1e-7||Math.abs(d.setLL[1]-ll[1])>1e-7){d.marker.setLngLat(ll);d.setLL=ll;moved=true}
  if(d.rotEl&&d.heading!=null&&(d.rot==null||angDiff(d.rot,d.heading)>0.5)){d.rot=d.heading;d.rotEl.style.transform=`rotate(${d.heading.toFixed(1)}deg)`}
 }
 function bounds(){try{const B=map.getBounds();const w=B.getWest(),e=B.getEast(),s=B.getSouth(),n=B.getNorth(),px=(e-w)*0.15,py=(n-s)*0.15;return[w-px,s-py,e+px,n+py]}catch{return null}}
 function frame(){
  raf=0;if(dead)return;const t=nowMs();const dt=last?Math.min(0.1,(t-last)/1000):1/60;last=t;let busy=false;const b=bounds();
  for(const d of drivers.values()){try{if(step(d,dt,t))busy=true;draw(d,b)}catch(e){warn(`driver ${d.id}`,e&&e.message||e)}}
  if(onProgress&&moved&&(t-progressAt>=250||!busy)){progressAt=t;moved=false;try{onProgress()}catch(e){warn("progress",e&&e.message||e)}}
  if(busy)raf=requestAnimationFrame(frame);else last=0;
 }
 return{
  track(id,marker,rotEl,lat,lng){if(dead)return;let d=drivers.get(id);if(d){d.marker=marker;d.rotEl=rotEl;return}d=new Driver(id,marker,rotEl,[lng,lat]);if(rotEl)rotEl.style.transition="none";drivers.set(id,d);wake()},
  untrack(id){drivers.delete(id)},
  has(id){return drivers.has(id)},
  // A reading: live (speed m/s, heading°, tsMs = the phone's capture time) or a poll's position.
  fix(id,{lat,lng,speed=null,heading=null,tsMs=null,poll=false}={}){const d=drivers.get(id);if(!d||!okNum(lat)||!okNum(lng)||lat===0&&lng===0)return;try{onFix(d,[lng,lat],speed,heading,tsMs,poll)}catch(e){warn(`fix ${id}`,e&&e.message||e)}},
  // The line he drives (key changes = another line); null = none (the streets).
  setLine(id,key,line){const d=drivers.get(id);if(!d)return;const k=line?key:null;if((d.line?d.line.key:null)===k)return;
   try{const P=!line?null:line.xs?line:pathOf(line);d.line=P?{key:k,P}:null;d.street=null;adoptLine(d);wake()}catch(e){warn(`line ${id}`,e&&e.message||e)}},
  hintHeading(id,deg){const d=drivers.get(id);if(d&&d.heading==null&&okNum(deg)){d.heading=deg;wake()}},
  pos(id){const d=drivers.get(id);if(!d)return null;const s=d.shown();return{lat:s[1],lng:s[0]}},
  // What is left of his line `key` from the arrow; null while he is not on it.
  remaining(id,key){const d=drivers.get(id);if(!d||d.mode!=="line"||!d.line||d.line.key!==key||d.f.shown==null)return null;return sliceFrom(d.line.P,d.f.shown)},
  // How far his last fix was from his line (metres; Infinity without one).
  lineOff(id){const d=drivers.get(id);return d?d.lineD:Infinity},
  destroy(){dead=true;if(raf)cancelAnimationFrame(raf);raf=0;drivers.clear();if(typeof document!=="undefined")document.removeEventListener("visibilitychange",onVis);try{map.off("move",onMove)}catch{}},
 };
}

// ── The driver's own nav line (GET /admin/trips/{id}/live → nav_route) ──
// Asked only when the poll's `nav_at` changes; at most once per 15 s per
// trip and 20 a minute in all (the panel's API budget is per account,
// CLAUDE.md #121). Shared by the Inicio and the Mapa.
const NAV_MIN_GAP_MS=15000,NAV_PER_MIN=20;
let navStore=null;
export function navRoutes(apiGet){
 if(navStore)return navStore;
 const cache=new Map(),want=new Map(),listeners=new Set(),stamps=[];let timer=0;
 const allowed=t=>{while(stamps.length&&t-stamps[0]>60000)stamps.shift();return stamps.length<NAV_PER_MIN};
 const tell=()=>{for(const f of listeners){try{f()}catch(e){warn("nav listener",e&&e.message||e)}}};
 const schedule=ms=>{if(timer)return;timer=setTimeout(()=>{timer=0;pump()},Math.max(250,ms))};
 function pump(){
  const t=Date.now();let next=Infinity;
  for(const[id,at]of want){const c=cache.get(id);if(c&&(c.at===at||c.inflight))continue;
   const wait=c&&c.askedAt?NAV_MIN_GAP_MS-(t-c.askedAt):0;if(wait>0){next=Math.min(next,wait);continue}
   if(!allowed(t)){next=Math.min(next,60000-(t-stamps[0])+50);break}
   stamps.push(t);const entry=c||{at:null,leg:null,coords:null,P:null};entry.inflight=true;entry.askedAt=t;cache.set(id,entry);
   Promise.resolve().then(()=>apiGet(`/admin/trips/${id}/live`,{retry:{maxAttempts:1}})).then(r=>{
    entry.inflight=false;const nr=r&&r.nav_route;
    if(nr&&Array.isArray(nr.coords)&&nr.coords.length>=2){const P=pathOf(nr.coords);entry.at=nr.at||at;entry.leg=nr.leg||null;entry.coords=P?coordsOf(P):null;entry.P=P}
    else{entry.at=at;entry.leg=null;entry.coords=null;entry.P=null}
    tell();if(want.has(id)&&want.get(id)!==entry.at)schedule(NAV_MIN_GAP_MS)})
   .catch(e=>{entry.inflight=false;warn(`nav route #${id} not read: ${e&&e.message||e}`);schedule(NAV_MIN_GAP_MS)})}
  if(next<Infinity)schedule(next);
 }
 navStore={
  // The trips the page shows now, with their poll's nav_at (null = none).
  sync(items){const keep=new Set();let changed=false;
   for(const[id,at]of items){keep.add(id);if(!at){want.delete(id);if(cache.has(id)&&!cache.get(id).inflight){cache.delete(id);changed=true}continue}want.set(id,at)}
   for(const id of[...want.keys()])if(!keep.has(id))want.delete(id);
   for(const id of[...cache.keys()])if(!keep.has(id)&&!cache.get(id).inflight)cache.delete(id);
   if(changed)tell();pump()},
  // {leg, coords (rounded), P} of a trip, or null.
  get(id){const c=cache.get(id);return c&&c.P?c:null},
  listen(f){listeners.add(f);return()=>listeners.delete(f)},
 };
 return navStore;
}
