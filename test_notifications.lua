
local calls={}
local logs={}
local timers={}
obslua={
 OBS_TEXT_INFO=1,OBS_TEXT_PASSWORD=2,OBS_TEXT_MULTILINE=3,OBS_PATH_FILE=1,LOG_WARNING=2,LOG_INFO=1,
 OBS_FRONTEND_EVENT_STREAMING_STARTED=1,OBS_FRONTEND_EVENT_STREAMING_STOPPED=2,
 obs_data_get_string=function(s,k)return s[k] or "" end,
 obs_data_get_bool=function(s,k)return s[k]==true end,
 obs_data_get_int=function(s,k)return s[k] or 1 end,
 obs_data_set_string=function(s,k,v)s[k]=v end,
 obs_data_set_bool=function(s,k,v)s[k]=v end,
 obs_data_set_default_bool=function(s,k,v)if s[k]==nil then s[k]=v end end,
 obs_data_set_default_int=function(s,k,v)if s[k]==nil then s[k]=v end end,
 obs_data_addref=function()end,obs_data_release=function()end,
 obs_frontend_add_event_callback=function(f)calls.on_event=f end,
 obs_frontend_remove_event_callback=function()end,
 obs_properties_create=function()return {}end,
 obs_properties_add_text=function(p,k,l,t)p[k]=l;return {}end,
 obs_properties_add_bool=function(p,k,l)p[k]=l;return {}end,
 obs_properties_add_list=function(p,k,l,...)p[k]=l;return {}end,
 obs_property_list_add_string=function()end,
 obs_data_set_default_string=function(s,k,v)if s[k]==nil then s[k]=v end end,
 obs_properties_add_path=function(p,k,l)p[k]=l;return {}end,
 obs_properties_add_button=function(p,k,l,f)p[k]=f;return {}end,
 obs_property_set_long_description=function()end,
 script_log=function(level,message)logs[#logs+1]={level=level,message=message}end,
 timer_add=function(f,ms)timers[f]=ms end,timer_remove=function(f)timers[f]=nil end
}
assert(loadfile("Live-Stream-Notifications 0.6.lua"))()
local s={start_editor_ready=true,start_rows=4,start_1_text="Welcome",start_1_b=true,start_2_text="",start_3_text="Купон: DEMO10",start_4_text="Link",start_4_url="https://example.com",end_message="Goodbye",bot_token="123456:INVALIDTESTONLY",chat_id="@mock",enable_start=true,enable_end=false,delete_start_message=true}
script_load(s)
assert(s.start_rich_html=="<b>Welcome</b>\n\nКупон: <code>DEMO10</code>\n<a href=\"https://example.com\">Link</a>",s.start_rich_html)
assert(s.end_rich_html=="Goodbye")
local p=script_properties()
assert(p.test_start_button and not p.start_rows and not p.start_advanced)
local defaults={};script_defaults(defaults);assert(defaults.enable_start==false and defaults.delete_start_message==false and defaults.include_twitch_title==false)
assert(s.bot_token=="123456:INVALIDTESTONLY" and s.chat_id=="@mock")
local save={};script_save(save);assert(save.start_rich_html==s.start_rich_html)
script_update(s);assert(s.start_rich_html==save.start_rich_html)

local function read(p)
 local f=assert(io.open(p,"rb"));local x=f:read("*a");f:close();return x
end
local seen={}
local response_queue={}
local actual_popen=io.popen
io.popen=function(cmd)
 local p=assert(cmd:match('%-%-config "([^"]+)"') or cmd:match("%-%-config '([^\']+)'"),cmd)
 local cfg=read(p)
 local method=assert(cfg:match('/([A-Za-z]+)"'))
 local event={method=method,config=cfg}
 local data=cfg:match('data%-binary = "(@[^"]+)"')
 if data then event.payload=read(data:sub(2):gsub("\\\\","\\")) end
 seen[#seen+1]=event
 local reply=table.remove(response_queue,1) or (method=="deleteMessage" and '{"ok":true,"result":true}\n__CURL_HTTP__200\n__CURL_EXIT__0' or '{"ok":true,"result":{"message_id":731}}\n__CURL_EXIT__0')
 return {read=function()return reply end,close=function()return true end}
end
local function reset() seen={};response_queue={};logs={} end
local function start() calls.on_event(1) end
local function stop() calls.on_event(2) end
local function set(k,v) s[k]=v;script_update(s) end
reset();start();assert(#seen==1 and seen[1].method=="sendMessage");assert(seen[1].payload:find("<code>DEMO10</code>",1,true))
stop();assert(#seen==2 and seen[2].method=="deleteMessage");assert(seen[2].payload:find('"message_id":731',1,true))
reset();set("start_media","C:/Test files/Demo.gif");start();assert(#seen==1 and seen[1].method=="sendAnimation" and seen[1].config:find("caption=",1,true));stop();assert(seen[2].method=="deleteMessage")
reset();set("start_media","C:/Test files/Demo.jpg");start();assert(#seen==1 and seen[1].method=="sendPhoto");stop()
reset();response_queue={'{"ok":false,"error_code":400}\n__CURL_EXIT__0'};start();assert(#seen==2 and seen[1].method=="sendPhoto" and seen[2].method=="sendMessage");stop()
reset();response_queue={'\n__CURL_EXIT__28'};start();assert(#seen==1 and seen[1].method=="sendPhoto");stop();assert(#seen==1)
reset();set("start_rich_html",string.rep("x",1025));start();assert(#seen==1 and seen[1].method=="sendMessage");stop()
reset();set("enable_start",false);set("enable_end",true);start();assert(#seen==0);stop();assert(#seen==1 and seen[1].method=="sendMessage")

-- Deletion is idempotent and only transient failures are retried.
reset();set("enable_end",false);set("enable_start",true);set("start_media_mode","none")
start();response_queue={'\n__CURL_HTTP__000\n__CURL_EXIT__28','{"ok":false,"error_code":400,"description":"Bad Request: message to delete not found"}\n__CURL_HTTP__400\n__CURL_EXIT__0'}
stop();assert(#seen==2 and #logs==1 and logs[1].level==obslua.LOG_INFO)
local retry,delay=next(timers);assert(retry and delay==1500)
stop();assert(#seen==2) -- duplicate stop cannot schedule extra deletion
retry();assert(#seen==3 and seen[2].payload==seen[3].payload and not next(timers))
assert(logs[#logs].message:find("уже отсутствует",1,true) and logs[#logs].level==obslua.LOG_INFO)
retry();stop();assert(#seen==3)
reset();start();response_queue={""} -- lost/empty response, as in the actual OBS warning
stop();retry=next(timers);assert(retry);retry();assert(#seen==3 and not next(timers))
assert(logs[#logs].message:find("анонс удалён",1,true))
reset();start();response_queue={'{"ok":false,"error_code":503}\n__CURL_HTTP__503\n__CURL_EXIT__0','\n__CURL_HTTP__000\n__CURL_EXIT__56'}
stop();retry=next(timers);assert(retry);retry();assert(#seen==3 and not next(timers))
assert(logs[#logs].level==obslua.LOG_WARNING and logs[#logs].message:find("curl 56",1,true))
retry();stop();assert(#seen==3)
reset();start();response_queue={'{"ok":false,"error_code":403,"description":"sensitive test value"}\n__CURL_HTTP__403\n__CURL_EXIT__0'}
stop();assert(#seen==2 and not next(timers) and logs[#logs].message:find("403",1,true))
assert(not logs[#logs].message:find("sensitive test value",1,true))
reset();start();response_queue={'{"ok":false,"error_code":429,"parameters":{"retry_after":60}}\n__CURL_HTTP__429\n__CURL_EXIT__0'}
stop();assert(#seen==2 and not next(timers))
reset();start();response_queue={'\n__CURL_HTTP__000\n__CURL_EXIT__28'}
stop();retry=next(timers);assert(retry)
set("chat_id","@another");retry();assert(#seen==2 and not next(timers));set("chat_id","@mock")
reset();start();set("chat_id","@another");stop();assert(#seen==1);set("chat_id","@mock")
reset();start();response_queue={'\n__CURL_HTTP__000\n__CURL_EXIT__28'}
stop();retry=next(timers);assert(retry)
script_unload();retry();assert(#seen==2 and not next(timers));script_load(s)
-- Snapshot mode, delayed timer, screenshot completion, and early stop.
reset();set("start_rich_html","Live test")
obslua.OBS_FRONTEND_EVENT_SCREENSHOT_TAKEN=77
local live=true
obslua.obs_frontend_streaming_active=function()return live end
local last="C:/Test files/old.png"
local took=0
obslua.obs_frontend_take_screenshot=function()took=took+1 end
obslua.obs_frontend_get_last_screenshot=function()return last end
local rawopen=io.open
io.open=function(p,m)if p=="C:/Test files/new.png" then return {close=function()end} end return rawopen(p,m) end
set("start_media_mode","none");
start();assert(#seen==1 and seen[1].method=="sendMessage");stop()
reset();set("start_media_mode","frame");start();assert(#seen==0 and took==0)
local c,ms=next(timers);assert(c and ms>=5000 and ms<=20000);c();assert(took==1 and #seen==0)
local timeout=next(timers);assert(timeout and timers[timeout]==12000)
calls.on_event(77);assert(#seen==0) -- old file never re-used
last="C:/Test files/new.png";calls.on_event(77);assert(#seen==1 and seen[1].method=="sendPhoto");assert(seen[1].config:find("new.png",1,true));assert(not next(timers));stop();assert(seen[2].method=="deleteMessage")
reset();start();c=next(timers);stop();assert(not next(timers));c();assert(#seen==0 and took==1) -- cancelled timer must not capture
reset();start();c=next(timers);c();timeout=next(timers);timeout();assert(#seen==1 and seen[1].method=="sendMessage");stop()
reset();obslua.obs_frontend_take_screenshot=nil;start();assert(#seen==1 and seen[1].method=="sendMessage");stop()
reset();live=false;obslua.obs_frontend_take_screenshot=function()took=took+1 end;last="C:/Test files/old.png"
local props=script_properties();props.preview_frame();last="C:/Test files/new.png";calls.on_event(77);assert(#seen==0 and not next(timers)) -- preview is always local
io.open=rawopen


-- Manual metadata is escaped, separated and title comes first.
reset();set("enable_start",true);set("metadata_mode","manual");set("include_twitch_category",true);set("include_twitch_title",true)
set("manual_title","Example <title>");set("manual_category","Game & Friends");set("start_media_mode","none")
start();assert(#seen==1 and seen[1].payload:find("<b>📺 Example &lt;title&gt;</b>\\n\\n<b>🎮 Категория: Game &amp; Friends</b>\\n\\nLive test",1,true))
stop()
io.popen=actual_popen
script_unload()
print("Notification tests passed (mocked network and OBS).")
return "Notification tests passed"
