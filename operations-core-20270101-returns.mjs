export const START='2026-12-31';
export const SCORE_START='2027-01-01';
export const CHANNELS=[['dine_in','داخل الفرع'],['takeaway','تيك أواي'],['direct_delivery','دليفري مباشر'],['website','الموقع / Bonbell'],['talabat','Talabat'],['other','أخرى']];
export const BRANCHES=['MOODZ 1','MOODZ G','MOODZ MD','MOODZ PORTO','BKLN PTS','BKLN TOFFIE','BKLN KORBA','BKLN PARK','BKLN G','BKLN PORTO','NINO JEANS','CALL-CENTER'];
export const PENALTY_BRANCHES=['BKLN PTS','BKLN TOFFIE','BKLN KORBA','BKLN PARK'];
export const MOODZ_BRANCHES=BRANCHES.filter(b=>b.startsWith('MOODZ '));
export const TALABAT_BRANCHES=BRANCHES.filter(b=>b.startsWith('MOODZ ')||b.startsWith('BKLN '));
export const RETURN_POINTS_PER_ORDER=0.25;
export const shift=(d,n)=>{const t=new Date(d+'T12:00:00Z');t.setUTCDate(t.getUTCDate()+n);return t.toISOString().slice(0,10)};
export const monthStart=d=>d.slice(0,7)+'-01';
export const monthEnd=d=>{const t=new Date(monthStart(d)+'T12:00:00Z');t.setUTCMonth(t.getUTCMonth()+1);t.setUTCDate(0);return t.toISOString().slice(0,10)};
export function dates(a,b){let out=[];for(let d=a;d<=b&&out.length<740;d=shift(d,1))out.push(d);return out;}
export function latest(rows,day){return rows.filter(r=>r.effective_from<=day).sort((a,b)=>b.effective_from.localeCompare(a.effective_from))[0]||null;}
export const stateAt=(states,branch,day)=>latest(states.filter(s=>s.branch===branch),day);
export function templatesAt(rows,branch,day,includeDisabled=false){const groups=new Map();for(const x of rows.filter(r=>r.branch===branch&&r.effective_from<=day)){const old=groups.get(x.group_key);if(!old||x.effective_from>old.effective_from)groups.set(x.group_key,x);}return [...groups.values()].filter(x=>includeDisabled||x.enabled!==false).sort((a,b)=>a.group_key.localeCompare(b.group_key));}
const valid=v=>v!==null&&v!==undefined&&v!==''&&Number.isFinite(Number(v))&&Number(v)>=0;
const sum=(rows,k)=>rows.reduce((a,r)=>a+(valid(r?.[k])?Number(r[k]):0),0);
const ratio=(a,b)=>valid(a)&&valid(b)&&Number(b)>0?Number(a)/Number(b):null;
const clamp=x=>Math.max(0,Math.min(1,x));
export function penalty({sold_units,waste_units,discount50_units}={},rules){if(![sold_units,waste_units,discount50_units].every(valid)||![sold_units,waste_units,discount50_units].every(x=>Number.isInteger(Number(x)))||Number(discount50_units)>Number(sold_units))return null;
 const total=Number(waste_units)+Number(discount50_units),sold=Number(sold_units),limit=Math.floor(sold*Number(rules.penalty_threshold)+1e-9),first=Math.min(total,limit),excess=total-first;
 return {sold,total,waste:Number(waste_units),discount:Number(discount50_units),ratio:sold?total/sold:null,first,excess,points:first*Number(rules.penalty_first)+excess*Number(rules.penalty_excess)};
}
const localDay=iso=>iso?new Intl.DateTimeFormat('en-CA',{timeZone:'Africa/Cairo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date(iso)):null;
export function checkCredit(template,check,resolution,today){if(!check)return {earned:0,reviewed:false,critical:false};if(check.status==='ok')return {earned:template.critical&&!String(check.critical_note||'').trim()?0:Number(template.weight),reviewed:true,critical:template.critical&&!String(check.critical_note||'').trim()};
 const documented=check.issue_points?.length&&String(check.action||'').trim()&&String(check.responsible||'').trim()&&check.due_date;
 const resolvedDay=localDay(resolution?.resolved_at);const overdue=check.due_date<today&&(!resolvedDay||resolvedDay>check.due_date);
 return {earned:documented&&!overdue?Number(template.weight):0,reviewed:true,overdue:!!overdue,critical:!!template.critical&&!resolution};
}
function salesTarget(branch,days,states,dailyTargets,monthlyTargets){let amount=0;for(const m of [...new Set(days.map(monthStart))]){const segment=days.filter(d=>monthStart(d)===m),daily=segment.map(d=>dailyTargets.find(t=>t.branch===branch&&t.target_date===d)?.target_amount);if(daily.every(v=>valid(v)&&Number(v)>0)){amount+=daily.reduce((s,x)=>s+Number(x),0);continue;}
 const activeInMonth=dates(m,monthEnd(m)).filter(d=>stateAt(states,branch,d)?.active),monthly=monthlyTargets.find(t=>t.branch===branch&&t.target_month===m)?.target_amount;
 // Monthly target fallback only on a fully covered active month; otherwise no guessed weekday mix.
 if(activeInMonth.length&&segment.length===activeInMonth.length&&valid(monthly)&&Number(monthly)>0){amount+=Number(monthly);continue;}
 return null;}return amount>0?amount:null;}
function reviewAchievement(branch,days,states,inputs,targets,counts,today){let actual=0,target=0;
 for(const month of [...new Set(days.map(monthStart))]){const part=days.filter(d=>monthStart(d)===month),first=part[0],last=part.at(-1),config=targets.find(x=>x.branch===branch&&x.target_month===month);if(!config||!valid(config.baseline_count)||!valid(config.target_count)||Number(config.target_count)<=0)return null;
 const operating=dates(month,monthEnd(month)).filter(d=>stateAt(states,branch,d)?.active);if(!operating.length)return null;
 const pre=inputs.find(x=>x.branch===branch&&x.input_date===shift(first,-1))?.google_count;
 const base=first===operating[0]?config.baseline_count:pre;
 let end=inputs.find(x=>x.branch===branch&&x.input_date===last)?.google_count;
 if(!valid(end)&&last===monthEnd(month)&&last<today)end=counts.find(x=>x.branch===branch&&x.target_month===month)?.actual_count;
 if(!valid(base)||!valid(end))return null;
 actual+=Math.max(0,Number(end)-Number(base));target+=Number(config.target_count)*part.length/operating.length;
 }return {actual,target,achievement:ratio(actual,target)};}
export function callCenterAchievement(days,inputs,states){
 const records=days.map(d=>inputs.find(x=>x.input_date===d));
 let expected=0,recorded=0,complaints=0,resolved=0;
 const byBranch={},dailyAverages=[];
 let completeComplaints=true;
 for(let i=0;i<days.length;i++){
  const x=records[i],d=days[i],active=TALABAT_BRANCHES.filter(b=>stateAt(states,b,d)?.active);
  expected+=active.length;
  if(!x||!valid(x.complaints)||!valid(x.resolved_complaints)||Number(x.resolved_complaints)>Number(x.complaints))completeComplaints=false;
  else{complaints+=Number(x.complaints);resolved+=Number(x.resolved_complaints)}
  const values=[];
  for(const branch of active){
   const v=x?.talabat_ratings?.[branch];
   if(valid(v)&&Number(v)<=5){values.push(Number(v));recorded++;(byBranch[branch]??=[]).push(Number(v))}
  }
  if(values.length)dailyAverages.push(values.reduce((a,b)=>a+b,0)/values.length);
 }
 const complaintRate=completeComplaints?(complaints===0?1:resolved/complaints):null;
 const talabatAverage=dailyAverages.length===days.length&&days.length?dailyAverages.reduce((a,b)=>a+b,0)/dailyAverages.length:null;
 const achievement=complaintRate==null||talabatAverage==null?null:(clamp(complaintRate)+clamp(talabatAverage/5))/2;
 return {achievement,actual:null,target:null,complaintRate,complaints:completeComplaints?complaints:null,resolved:completeComplaints?resolved:null,talabatAverage,ratingCount:recorded,expectedCount:expected,branchRatings:Object.fromEntries(Object.entries(byBranch).map(([b,v])=>[b,{average:v.reduce((a,n)=>a+n,0)/v.length,count:v.length}]))};
}
function serviceAchievement(kind,days,inputs,rules){if(inputs.length!==days.length)return null;const metrics=[['contacts_total','contacts_on_time','contact_goal'],['online_orders','on_time_orders','order_goal'],['complaints','resolved_complaints','complaint_goal']];let rates=[];
 for(const [den,num,goal] of metrics){if(!inputs.every(x=>valid(x[den])&&valid(x[num])))return null;const d=sum(inputs,den),n=sum(inputs,num);if(n>d)return null;if(d===0)continue;if(!valid(rules[goal])||Number(rules[goal])<=0)return null;rates.push(clamp(n/d/(Number(rules[goal])/100)));}
 if(!rates.length)return null;return {achievement:rates.reduce((a,b)=>a+b,0)/rates.length,actual:null,target:null};}
export function computeScores({states,templates,checks,resolutions,inputs,rules,revenue,dailyTargets,monthlyTargets,googleTargets,googleCounts,from,to,today}){
 const checkMap=new Map(checks.map(c=>[c.template_id+'|'+c.check_date,c])),resolutionMap=new Map(resolutions.map(r=>[r.check_id,r]));
 const end=to<today?to:today;const whole=dates(from<SCORE_START?SCORE_START:from,end),segments=new Map(),out=[];
 for(const branch of BRANCHES){for(const day of whole){const st=stateAt(states,branch,day);if(!st?.active)continue;const rule=latest(rules.filter(x=>x.branch===branch),day);const key=[branch,st.manager_name,rule?.effective_from||'none'].join('|');if(!segments.has(key))segments.set(key,{branch,manager:st.manager_name,kind:st.kind,rule,days:[]});segments.get(key).days.push(day);}}
 for(const seg of segments.values()){
 const {branch,days,rule,manager,kind}=seg;const daySet=new Set(days),rr=revenue.filter(x=>x.branch===branch&&daySet.has(x.revenue_date)),ii=inputs.filter(x=>x.branch===branch&&daySet.has(x.input_date));
 const sales=rr.length?sum(rr,'revenue'):null,target=salesTarget(branch,days,states,dailyTargets,monthlyTargets),salesAch=rr.length===days.length&&rr.every(r=>valid(r.revenue))?ratio(sales,target):null;
 let earned=0,possible=0,reviewed=0,groups=0,criticalOpen=0,overdue=0,templateMissing=false;
 for(const day of days){const ts=templatesAt(templates,branch,day).filter(t=>t.frequency==='daily');if(!ts.length)templateMissing=true;for(const t of ts){const c=checkMap.get(t.id+'|'+day),res=c&&resolutionMap.get(c.id);const cr=checkCredit(t,c,res,today);earned+=cr.earned;possible+=Number(t.weight);groups++;if(cr.reviewed)reviewed++;if(cr.critical)criticalOpen++;if(cr.overdue)overdue++;}}
 const checkAch=templateMissing?null:ratio(earned,possible);
 const reviews=kind==='fnb'||kind==='brooklyn'||branch==='NINO JEANS'?reviewAchievement(branch,days,states,inputs,googleTargets,googleCounts,today):kind==='online'?callCenterAchievement(days,ii,states):rule?serviceAchievement(kind,days,ii,rule):null;
 const penalized=PENALTY_BRANCHES.includes(branch),moodz=MOODZ_BRANCHES.includes(branch);let pen=null,waste=null,discount=null,units=null,wasteRatio=null,returnedOrders=null;
 if(rule&&penalized){const ps=days.map(d=>penalty(ii.find(x=>x.input_date===d),rule));if(ps.every(Boolean)){pen=sum(ps,'points')/days.length;waste=sum(ps,'waste');discount=sum(ps,'discount');units=sum(ps,'sold');wasteRatio=ratio(waste+discount,units);}}else if(moodz){const values=days.map(d=>ii.find(x=>x.input_date===d)?.returned_orders),recorded=values.filter(v=>valid(v)&&Number.isInteger(Number(v)));if(recorded.length) returnedOrders=recorded.reduce((a,v)=>a+Number(v),0);if(recorded.length===days.length)pen=returnedOrders*RETURN_POINTS_PER_ORDER;}else if(!penalized)pen=0;
 const salesPts=salesAch!=null&&rule?clamp(salesAch)*Number(rule.sales_weight):null,checkPts=checkAch!=null&&rule?clamp(checkAch)*Number(rule.check_weight):null,thirdPts=reviews?.achievement!=null&&rule?clamp(reviews.achievement)*Number(rule.third_weight):null;
 const base=[salesPts,checkPts,thirdPts].every(x=>x!=null)?salesPts+checkPts+thirdPts:null,score=base!=null&&pen!=null?Math.max(0,Math.min(100,base-pen)):null;
 const channels={};for(const [key] of CHANNELS){const present=ii.filter(x=>valid(x.channel_sales?.[key]));channels[key]=present.length?present.reduce((s,x)=>s+Number(x.channel_sales[key]),0):null;}
 const missing=[];if(!rule)missing.push('إعدادات التقييم');if(salesAch==null)missing.push('المبيعات / التارجت');if(checkAch==null)missing.push('التشيك ليست');if(reviews?.achievement==null){if(kind==='online'){if(reviews?.complaintRate==null)missing.push('الشكاوى المستلمة والمحلولة');if(reviews?.talabatAverage==null)missing.push('تقييم Talabat لكل يوم تشغيل')}else missing.push(kind==='fnb'||kind==='brooklyn'||branch==='NINO JEANS'?'Google Reviews':'مؤشرات الخدمة / تارجتاتها');}if(pen==null)missing.push(moodz?'عدد الأوردرات المرتجعة (سجّل صفرًا عند عدم وجود مرتجع)':'وحدات البيع والهالك والـ50%');
 out.push({branch,manager,kind,from:days[0],to:days.at(-1),days:days.length,sales,target,salesAch,checkAch,thirdAch:reviews?.achievement??null,reviews,earned,possible,reviewed,groups,criticalOpen,overdue,waste,discount,units,wasteRatio,returnedOrders,penalty:pen,base,score,salesPts,checkPts,thirdPts,channels,retailDiscountUnits:ii.some(x=>valid(x.retail_discount_units))?sum(ii,'retail_discount_units'):null,retailDiscountSales:ii.some(x=>valid(x.retail_discount_sales))?sum(ii,'retail_discount_sales'):null,retailOfferSales:ii.some(x=>valid(x.retail_offer_sales))?sum(ii,'retail_offer_sales'):null,missing,provisional:days.includes(today)});
 }return out;
}


