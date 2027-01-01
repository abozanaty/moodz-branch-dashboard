import { createClient } from "npm:@supabase/supabase-js@2";
const cors={"Access-Control-Allow-Origin":"*","Access-Control-Allow-Headers":"authorization,x-client-info,apikey,content-type","Access-Control-Allow-Methods":"POST,OPTIONS","Content-Type":"application/json; charset=utf-8"};
const reply=(body:unknown,status=200)=>new Response(JSON.stringify(body),{status,headers:cors});
const branches=["BKLN PTS","BKLN KORBA","BKLN TOFFIE","BKLN PORTO","BKLN G","BKLN PARK","MOODZ 1","MOODZ G","MOODZ MD","MOODZ PORTO","CALL-CENTER","NINO JEANS"];
Deno.serve(async(req:Request)=>{
 if(req.method==="OPTIONS")return new Response("ok",{headers:cors});
 if(req.method!=="POST")return reply({error:"Method not allowed"},405);
 try{
 const url=Deno.env.get("SUPABASE_URL")!,anon=Deno.env.get("SUPABASE_ANON_KEY")!,key=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
 const token=(req.headers.get("Authorization")||"").replace(/^Bearer\s+/i,"");
 if(!token)return reply({error:"Unauthorized"},401);
 const auth=createClient(url,anon,{auth:{persistSession:false}}),admin=createClient(url,key,{auth:{persistSession:false}});
 const {data:session,error:sessionError}=await auth.auth.getUser(token);
 if(sessionError||!session.user)return reply({error:"Invalid session"},401);
 const caller=session.user.id;
 const {data:me,error:meError}=await admin.from("profiles").select("role").eq("id",caller).single();
 if(meError||me?.role!=="admin")return reply({error:"Admin permission required"},403);
 const body=await req.json();
 if(body.action==="list"){
 const [p,a,u]=await Promise.all([admin.from("profiles").select("id,display_name,role"),admin.from("user_branch_access").select("user_id,branch,access_level"),admin.auth.admin.listUsers({page:1,perPage:1000})]);
 if(p.error||a.error||u.error)throw p.error||a.error||u.error;
 return reply({users:u.data.users.map(x=>{const info=p.data.find(y=>y.id===x.id);return {id:x.id,email:x.email||"",display_name:info?.display_name||"",role:info?.role||"unassigned",confirmed:!!x.email_confirmed_at,banned:!!x.banned_until&&Date.parse(x.banned_until)>Date.now(),last_sign_in_at:x.last_sign_in_at||null,branches:a.data.filter(z=>z.user_id===x.id).map(z=>({branch:z.branch,access_level:z.access_level}))}}),branches,caller});
 }
 if(body.action==="save"){
 const id=String(body.user_id||""),name=String(body.display_name||"").trim(),role=String(body.role||"");
 if(!name||name.length>100||!["editor","viewer","cm","pa","admin","accounts","admin_manager"].includes(role))return reply({error:"راجع الاسم والدور"},400);
 const assignment=Array.isArray(body.branches)?body.branches:[];
 if(assignment.some((x:any)=>!branches.includes(String(x.branch))||!["view","edit"].includes(x.access_level)))return reply({error:"Invalid branch assignment"},400);
 const unique=new Map<string,string>();for(const x of assignment)unique.set(String(x.branch),role==="editor"?String(x.access_level):"view");
 const valid=["pa","admin","accounts","admin_manager"].includes(role)?[]:[...unique].map(([branch,access_level])=>({branch,access_level}));
 if(["editor","viewer","cm"].includes(role)&&!valid.length)return reply({error:"خصص فرعًا واحدًا على الأقل"},400);
 if(id){
 const {data:target,error:e}=await admin.auth.admin.getUserById(id);if(e||!target.user)return reply({error:"الحساب غير موجود"},404);
 const {data:old,error:o}=await admin.from("profiles").select("role").eq("id",id).maybeSingle();if(o)throw o;
 if(old?.role==="admin"&&role!=="admin")return reply({error:"إزالة صلاحية Owner غير متاحة من هذه الشاشة"},400);
 if(old?.role!=="admin"&&role==="admin"&&body.confirm_owner!==true)return reply({error:"يجب تأكيد منح صلاحية Owner"},400);
 const {error}=await admin.rpc("mdaily_save_profile_access",{p_user:id,p_name:name,p_role:role,p_branches:valid,p_actor:caller});if(error)throw error;
 return reply({ok:true,user_id:id});
 }
 if(role==="admin"&&body.confirm_owner!==true)return reply({error:"يجب تأكيد منح صلاحية Owner"},400);
 const email=String(body.email||"").toLowerCase().trim(),password=String(body.password||"");
 if(!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)||password.length<12)return reply({error:"اسم دخول صحيح وكلمة مرور 12 حرفًا على الأقل"},400);
 const {data:created,error}=await admin.auth.admin.createUser({email,password,email_confirm:true});
 if(error||!created.user)throw error||new Error("تعذر إنشاء الحساب");
 const {error:profileError}=await admin.rpc("mdaily_save_profile_access",{p_user:created.user.id,p_name:name,p_role:role,p_branches:valid,p_actor:caller});
 if(profileError){await admin.auth.admin.deleteUser(created.user.id);throw profileError}
 return reply({ok:true,user_id:created.user.id});
 }
 if(body.action==="reset_password"){
 const id=String(body.user_id||""),password=String(body.password||"");
 if(password.length<12)return reply({error:"كلمة المرور 12 حرفًا على الأقل"},400);
 const {data:p,error}=await admin.from("profiles").select("role").eq("id",id).maybeSingle();if(error)throw error;
 if(!p||p.role==="admin")return reply({error:"إعادة تعيين كلمة مرور Admin غير متاحة من هذه الشاشة"},400);
 const {error:reset}=await admin.auth.admin.updateUserById(id,{password});if(reset)throw reset;return reply({ok:true,user_id:id});
 }
 return reply({error:"Unknown action"},400);
 }catch(e){return reply({error:typeof e==="object"&&e&&"message" in e?String(e.message):"تعذر إتمام الطلب"},500)}
});
