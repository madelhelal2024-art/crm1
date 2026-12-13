// Vercel function; all Supabase requests use caller JWT and publishable key.
// No service-role key. No persistent token storage; no real data until pilot gate.
const resources={
 contacts:['name','email','phone_e164','phone_original','company_name','source','notes','contact_consent','archived_at'],
 leads:['title','contact_id','source','status','disqualification_reason'],
 deals:['title','contact_id','stage','amount','currency','loss_reason'],
 tasks:['title','contact_id','deal_id','due_at','status','priority']
};
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
module.exports=async(req,res)=>{
 res.setHeader('Cache-Control','no-store');
 res.setHeader('X-Content-Type-Options','nosniff');
 const url=process.env.SUPABASE_URL?.replace(/\/$/,'');
 const key=process.env.SUPABASE_PUBLISHABLE_KEY;
 const enabled=process.env.CRM_PILOT_ENABLED==='true'&&!!url&&!!key&&/^https:\/\/[a-z0-9]+\.supabase\.co$/.test(url)&&key.startsWith('sb_publishable_');
 const body=req.body||{};
 const op=req.query.op;
 if(req.method==='GET'&&op==='health')return res.status(200).json({configured:enabled,mode:enabled?'pilot':'demo-only'});
 if(!enabled)return res.status(503).json({error:'Pilot is not configured or enabled'});
 if(!['GET','POST','PATCH'].includes(req.method))return res.status(405).json({error:'Method not allowed'});
 if(req.method!=='GET'&&(!req.headers.origin||req.headers.origin!=='https://'+req.headers.host))return res.status(403).json({error:'Origin not allowed'});
 const token=String(req.headers.authorization||'').match(/^Bearer ([A-Za-z0-9._-]+)$/)?.[1];
 const headers={apikey:key,'Content-Type':'application/json'};
 if(token)headers.Authorization='Bearer '+token;
 async function upstream(path,method='GET',data,prefer){
  const r=await fetch(url+path,{method,headers:{...headers,...(prefer?{Prefer:prefer}:{})},...(data===undefined?{}:{body:JSON.stringify(data)}),signal:AbortSignal.timeout(15000)});
  const raw=await r.text();let result;try{result=JSON.parse(raw)}catch{result=null}
  if(!r.ok){const e=new Error('Request rejected');e.status=r.status;e.code=result?.code;throw e}
  return result;
 }
 try{
  if(op==='login'&&req.method==='POST'){
   if(typeof body.email!=='string'||typeof body.password!=='string'||body.email.length>254||body.password.length>256)return res.status(400).json({error:'Invalid credentials'});
   const s=await upstream('/auth/v1/token?grant_type=password','POST',{email:body.email,password:body.password});
   return res.json({access_token:s.access_token,user:{id:s.user.id},expires_in:s.expires_in});
  }
  if(!token)return res.status(401).json({error:'Authentication required'});
  const u=await upstream('/auth/v1/user');
  if(op==='logout'&&req.method==='POST'){await upstream('/auth/v1/logout','POST');return res.json({ok:true})}
  if(op==='workspaces'&&req.method==='GET')return res.json(await upstream('/rest/v1/memberships?select=tenant_id,role,tenants(id,name,sector,status,currency,timezone)&active=eq.true'));
  if(op==='bootstrap'&&req.method==='POST'){
   if(typeof body.name!=='string'||!body.name.trim()||body.name.length>160||!['general','real_estate','b2b'].includes(body.sector))return res.status(400).json({error:'Invalid workspace'});
   return res.json(await upstream('/rest/v1/rpc/bootstrap_workspace','POST',{p_name:body.name,p_sector:body.sector}));
  }
  const tenant=String(req.query.tenant||'');
  if(!uuid.test(tenant))return res.status(400).json({error:'Invalid workspace'});
  if(op==='audit'&&req.method==='GET')return res.json(await upstream('/rest/v1/crm_audit?tenant_id=eq.'+tenant+'&order=occurred_at.desc&limit=100'));
  if(op==='report'&&req.method==='GET'){
   const from=String(req.query.from||''),to=String(req.query.to||'');
   const start=Date.parse(from),end=Date.parse(to);
   if(!Number.isFinite(start)||!Number.isFinite(end)||end<=start||end-start>366*86400000)return res.status(400).json({error:'Invalid date range'});
   return res.json(await upstream('/rest/v1/rpc/crm_report','POST',{p_tenant:tenant,p_from:new Date(start).toISOString(),p_to:new Date(end).toISOString()}));
  }
  if(op==='stage_history'&&req.method==='GET'){
   const id=String(req.query.id||'');if(!uuid.test(id))return res.status(400).json({error:'Invalid deal'});
   return res.json(await upstream('/rest/v1/deal_stage_history?tenant_id=eq.'+tenant+'&deal_id=eq.'+id+'&order=occurred_at.desc&limit=100'));
  }
  const kind=String(req.query.kind||'');if(!Object.hasOwn(resources,kind))return res.status(400).json({error:'Unknown resource'});
  const base='/rest/v1/'+kind;
  if(op==='list'&&req.method==='GET'){
   const offset=Number(req.query.offset||0);
   if(!Number.isSafeInteger(offset)||offset<0||offset>1000000)return res.status(400).json({error:'Invalid offset'});
   return res.json(await upstream(base+'?tenant_id=eq.'+tenant+'&order=created_at.desc,id.asc&limit=100&offset='+offset+(kind==='contacts'?'&archived_at=is.null':'')));
  }
  const data={};for(const k of resources[kind])if(Object.hasOwn(body,k))data[k]=body[k];
  if(op==='create'&&req.method==='POST'){
   const r=await upstream(base,'POST',{...data,tenant_id:tenant,owner_id:u.id},'return=representation');return res.status(201).json(r[0]);
  }
  if(op==='update'&&req.method==='PATCH'){
   if(!uuid.test(body.id||'')||!Number.isInteger(body.version)||body.version<1)return res.status(400).json({error:'Invalid id or version'});
   const r=await upstream(base+'?tenant_id=eq.'+tenant+'&id=eq.'+body.id+'&version=eq.'+body.version,'PATCH',data,'return=representation');
   if(!r.length)return res.status(409).json({error:'Record changed, is unavailable or permission was denied. Reload.'});return res.json(r[0]);
  }
  return res.status(405).json({error:'Unsupported operation'});
 }catch(e){return res.status([400,401,403,404,409,422,429].includes(e.status)?e.status:502).json({error:e.status===401?'Session expired or credentials invalid':e.code==='23505'?'Duplicate record':'Request rejected; check permissions, validation or configuration'})}
};
