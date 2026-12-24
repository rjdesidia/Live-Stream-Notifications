--[=[
MIT License

Copyright (c) 2025 rjdesidia

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

]=]
obs = obslua
local token, chat, start_html, end_html, media_path = "", "", "", "", ""
local enable_start, enable_end, delete_start = true, false, false
local media_mode = "file"
local sent_start
local pending_delete
local function cancel_delete_retry()
    if pending_delete then
        obs.timer_remove(pending_delete)
        pending_delete=nil
    end
end
local MAX_ROWS = 16
local prefixes = {"start", "end"}
local cached = {}
local windows = package.config:sub(1,1) == "\\"

local function html(s)
    return (s or ""):gsub("&","&amp;"):gsub("<","&lt;"):gsub(">","&gt;"):gsub('"',"&quot;")
end
local function unhtml(s)
    return s:gsub("&quot;",'"'):gsub("&gt;",">"):gsub("&lt;","<"):gsub("&amp;","&")
end
local function json(s)
    local esc = {['\\']='\\\\',['"']='\\"',['\b']='\\b',['\f']='\\f',['\n']='\\n',['\r']='\\r',['\t']='\\t'}
    return (s or ""):gsub('[%c\\"]',function(c) return esc[c] or string.format("\\u%04x",c:byte()) end)
end
local function temp_path()
    local ok,p = pcall(os.tmpname)
    if not ok or not p then return nil end
    if windows and not p:match("^%a:[/\\]") and not p:match("^\\\\") then
        local dir = os.getenv("TEMP") or os.getenv("TMP")
        if dir then p=dir.."\\"..(p:match("[^/\\]+$") or p) end
    end
    return p
end
local function shell_quote(p)
    if windows then
        if p:find('[%%"\r\n]') then return nil end
        return '"'..p..'"'
    end
    return "'"..p:gsub("'","'\\''").."'"
end
local function write_temp(data)
    local p=temp_path()
    if not p then return nil end
    local f=io.open(p,"wb")
    if not f then return nil end
    local ok=f:write(data)
    local closed=f:close()
    if not ok or not closed then os.remove(p); return nil end
    return p
end
-- Curl config values are escaped independently of shell quoting.
local function config_value(s)
    return '"'..s:gsub("\\","\\\\"):gsub('"','\\"'):gsub("\r","\\r"):gsub("\n","\\n"):gsub("\t","\\t")..'"'
end
local function form_file(path)
    return '@"'..path:gsub("\\","\\\\"):gsub('"','\\"')..'"'
end
local function curl_config(method, payload, field, path, caption)
    local c = "url = "..config_value("https://api.telegram.org/bot"..token.."/"..method).."\n"
    if field then
        c=c.."form-string = "..config_value("chat_id="..chat).."\n"
          .."form-string = "..config_value("parse_mode=HTML").."\n"
          .."form-string = "..config_value("caption="..caption).."\n"
          .."form = "..config_value(field.."="..form_file(path)).."\n"
    else
        c=c.."header = "..config_value("Content-Type: application/json").."\n"
          .."data-binary = "..config_value("@"..payload).."\n"
    end
    return c.."write-out = "..config_value("\n__CURL_HTTP__%{http_code}\n__CURL_EXIT__%{exitcode}").."\n"
end
-- Return success, confirmed rejection (safe text fallback), or uncertain.
local function request(method, body, field, path, caption)
    if not token:match("^%d+:[A-Za-z0-9_%-]+$") or chat=="" then
        obs.script_log(obs.LOG_WARNING,"Telegram: проверьте токен и ID канала."); return nil,"local"
    end
    local datafile
    if not field then datafile=write_temp(body); if not datafile then return nil,"local" end end
    local cfg=write_temp(curl_config(method,datafile,field,path,caption))
    local quoted=cfg and shell_quote(cfg)
    if not quoted then
        if cfg then os.remove(cfg) end
        if datafile then os.remove(datafile) end
        obs.script_log(obs.LOG_WARNING,"Telegram: не удалось подготовить временный запрос.")
        return nil,"local"
    end
    local cmd=(windows and "curl.exe" or "curl").." --silent --connect-timeout 4 --max-time "..(field and "90" or "12").." --config "..quoted
    local ok,h=pcall(io.popen,cmd)
    local response
    if ok and h then response=h:read("*a"); h:close() end
    os.remove(cfg)
    if datafile then os.remove(datafile) end
    local confirmed=response and response:find('"ok"%s*:%s*true')
    local exit=response and response:match("__CURL_EXIT__(%d+)%s*$")
    local http=response and response:match("__CURL_HTTP__(%d%d%d)")
    local code=response and response:match('"error_code"%s*:%s*(%d+)')
    local rejected=response and response:find('"ok"%s*:%s*false') and code
    if method=="deleteMessage" then
        -- Repeating deletion of the same captured message ID cannot publish a duplicate.
        if confirmed and response:find('"result"%s*:%s*true') then return response,"ok" end
        local description=response and response:match('"description"%s*:%s*"([^"]*)"')
        if rejected and code=="400" and description then
            description=description:lower()
            if description=="bad request: message to delete not found" or description=="message to delete not found" then
                return response,"absent"
            end
        end
        local status=rejected and code or (http and tonumber(http)>=400 and http)
        if status then return nil,status:match("^5%d%d$") and "retry" or "rejected","HTTP/API "..status end
        local transient={["6"]=true,["7"]=true,["18"]=true,["28"]=true,["52"]=true,["55"]=true,["56"]=true}
        return nil,(not exit or exit=="0" or transient[exit]) and "retry" or "local",exit and ("curl "..exit) or "нет кода ответа"
    end
    if confirmed then return response,"ok" end
    if exit=="26" then return nil,"local" end
    obs.script_log(obs.LOG_WARNING,"Telegram "..method..": "..(rejected and ("API "..code) or "нет подтверждения; повтор не выполняется."))
    -- A 5xx/429 response is not a suitable trigger for immediate retry.
    if rejected and (code=="400" or code=="413" or code=="415") then return nil,"rejected" end
    return nil,"uncertain"
end

local function plain(s)
    return unhtml((s or ""):gsub("<[^>]+>",""))
end
local function utf16len(s)
    local n=0
    for i=1,#s do
        local b=s:byte(i)
        if b<128 or b>=192 then n=n+1; if b>=240 then n=n+1 end end
    end
    return n
end
local function text_send(message)
    return request("sendMessage",string.format('{"chat_id":"%s","text":"%s","parse_mode":"HTML"}',json(chat),json(message)))
end
local function media_method(path)
    local ext=path:lower():match("%.([^%.\\/]+)$")
    if ext=="gif" then return "sendAnimation","animation" end
    if ext=="jpg" or ext=="jpeg" or ext=="png" then return "sendPhoto","photo" end
end
local function send(message,is_start,override_media)
    local chosen_media=override_media~=nil and override_media or media_path
    if chat=="" or message=="" then return end
    local response
    if is_start and chosen_media~="" then
        local method,field=media_method(chosen_media)
        if method and utf16len(plain(message))<=1024 then
            local reason
            response,reason=request(method,nil,field,chosen_media,message)
            if not response and (reason=="rejected" or reason=="local") then response=text_send(message) end
        else
            obs.script_log(obs.LOG_WARNING,"Telegram: вложение или длина подписи не подходит, отправляется полный текст.")
            response=text_send(message)
        end
    else
        response=text_send(message)
    end
    local id=response and tonumber(response:match('"message_id"%s*:%s*(%d+)'))
    if is_start and id then
        cancel_delete_retry()
        sent_start={id=id,chat=chat,token=token}
    end
    return id
end
local function delete_previous()
    local p=sent_start
    if not p or pending_delete then return end
    if chat~=p.chat or token~=p.token or chat=="" then
        sent_start=nil
        obs.script_log(obs.LOG_WARNING,"Telegram: настройки канала или бота изменились; старый анонс не удаляется.")
        return
    end
    local payload=string.format('{"chat_id":"%s","message_id":%d}',json(p.chat),p.id)
    local function finish(r,reason,detail)
        if sent_start==p then sent_start=nil end
        if reason=="absent" then
            obs.script_log(obs.LOG_INFO,"Telegram: анонс уже отсутствует.")
        elseif r then
            obs.script_log(obs.LOG_INFO,"Telegram: анонс удалён.")
        else
            obs.script_log(obs.LOG_WARNING,"Telegram: удаление анонса не подтверждено ("..(detail or reason or "неизвестно").."); проверьте канал.")
        end
    end
    local r,reason,detail=request("deleteMessage",payload)
    if reason~="retry" then finish(r,reason,detail);return end
    obs.script_log(obs.LOG_INFO,"Telegram: нет подтверждения удаления ("..(detail or "неизвестно").."); одна повторная попытка через 1,5 сек.")
    local retry
    retry=function()
        if pending_delete~=retry then return end
        cancel_delete_retry()
        if sent_start~=p or not delete_start or chat~=p.chat or token~=p.token then return end
        finish(request("deleteMessage",payload))
    end
    pending_delete=retry
    obs.timer_add(retry,1500)
end
local function valid_url(s)
    return s:match("^https?://[^%s<>\"']+$") or s:match("^tg://[^%s<>\"']+$")
end
local function render_row(row)
    local text=html(row.text)
    if text=="" then return "" end
    if row.b then text="<b>"..text.."</b>" end
    if row.i then text="<i>"..text.."</i>" end
    if row.u then text="<u>"..text.."</u>" end
    if row.url~="" then
        if valid_url(row.url) then text='<a href="'..html(row.url)..'">'..text..'</a>'
        else obs.script_log(obs.LOG_WARNING,"Telegram: некорректная ссылка в строке, отправляется без ссылки.") end
    end
    return text
end
local function render(rows)
    local out={}
    for i,row in ipairs(rows) do out[i]=render_row(row) end
    return table.concat(out,"\n")
end
-- Parse only full-line styles; preserve the complete HTML in advanced mode for complex markup.
local function parse_row(line)
    local row={text="",url="",b=false,i=false,u=false}
    while true do
        local url,inside=line:match('^<a href="([^"]+)">(.*)</a>$')
        if url and row.url=="" then row.url=unhtml(url); line=inside
        else
            local tag,body=line:match("^<([biu])>(.*)</%1>$")
            if tag and not row[tag] then row[tag]=true; line=body else break end
        end
    end
    if line:find("[<>]") or line:find("&[^;]+;") and unhtml(line):find("&[^;]+;") then return nil end
    row.text=unhtml(line)
    if row.url~="" and not valid_url(row.url) then return nil end
    return row
end
local function parse_lines(s)
    local rows={}
    s=(s or ""):gsub("\r\n","\n"):gsub("\r","\n")
    for line in (s.."\n"):gmatch("(.-)\n") do
        local row=parse_row(line)
        if not row or #rows>=MAX_ROWS then return nil end
        rows[#rows+1]=row
    end
    return rows
end
local function field(prefix,n,key) return prefix.."_"..n.."_"..key end
local function initialize(settings,prefix)
    if obs.obs_data_get_bool(settings,prefix.."_editor_ready") then return end
    local original=obs.obs_data_get_string(settings,prefix.."_message")
    local rows=parse_lines(original)
    if rows then
        for n,r in ipairs(rows) do
            if prefix=="start" and r.text:find("Добро пожаловать на трансляцию!",1,true) then r.b=true end
            obs.obs_data_set_string(settings,field(prefix,n,"text"),r.text)
            obs.obs_data_set_string(settings,field(prefix,n,"url"),r.url)
            for _,k in ipairs({"b","i","u"}) do obs.obs_data_set_bool(settings,field(prefix,n,k),r[k]) end
        end
        obs.obs_data_set_int(settings,prefix.."_rows",#rows)
        obs.obs_data_set_bool(settings,prefix.."_advanced",false)
    else
        obs.obs_data_set_bool(settings,prefix.."_advanced",true)
    end
    obs.obs_data_set_bool(settings,prefix.."_editor_ready",true)
end
local function read_editor(settings,prefix)
    local advanced=obs.obs_data_get_bool(settings,prefix.."_advanced")
    local count=math.max(1,math.min(MAX_ROWS,obs.obs_data_get_int(settings,prefix.."_rows")))
    cached[prefix]={advanced=advanced,count=count}
    if advanced then return obs.obs_data_get_string(settings,prefix.."_message") end
    local rows={}
    for n=1,count do
        local r={}
        for _,k in ipairs({"text","url"}) do r[k]=obs.obs_data_get_string(settings,field(prefix,n,k)) end
        for _,k in ipairs({"b","i","u"}) do r[k]=obs.obs_data_get_bool(settings,field(prefix,n,k)) end
        rows[n]=r
    end
    return render(rows)
end

-- 0.6: Windows rich-text editor. No token or channel ID is passed to the editor.
local editor_settings, active_editor
local editor_source = [===[
param([string]$InputFile,[string]$ResultFile,[string]$Title,[switch]$SelfTest)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName PresentationFramework,PresentationCore,WindowsBase,System.Xaml,Microsoft.VisualBasic
$utf8=New-Object System.Text.UTF8Encoding($false)
$normal=New-Object System.Windows.Media.FontFamily('Segoe UI')
$mono=New-Object System.Windows.Media.FontFamily('Consolas')
function EscapeHtml([string]$s) {
    return $s.Replace('&','&amp;').Replace('<','&lt;').Replace('>','&gt;').Replace('"','&quot;')
}
function ValidUrl([string]$u) {
    return ($u -match '^(https?://|tg://)[^\s<>"'']+$')
}
function ImportNode($n,$inlines) {
    if($n.NodeType -in [System.Xml.XmlNodeType]::Text,[System.Xml.XmlNodeType]::Whitespace,[System.Xml.XmlNodeType]::SignificantWhitespace,[System.Xml.XmlNodeType]::CDATA) {
        $parts=([string]$n.Value).Replace([string][char]13,'').Split([char]10)
        for($i=0;$i -lt $parts.Count;$i++){
            if($i -gt 0){$inlines.Add((New-Object System.Windows.Documents.LineBreak))}
            if($parts[$i].Length -gt 0){$inlines.Add((New-Object System.Windows.Documents.Run($parts[$i])))}
        }
        return
    }
    if($n.NodeType -ne [System.Xml.XmlNodeType]::Element){return}
    switch($n.Name.ToLowerInvariant()){
        {$_ -in 'b','strong'} {$e=New-Object System.Windows.Documents.Bold;break}
        {$_ -in 'i','em'} {$e=New-Object System.Windows.Documents.Italic;break}
        {$_ -in 'u','ins'} {$e=New-Object System.Windows.Documents.Underline;break}
        {$_ -in 's','strike','del'} {$e=New-Object System.Windows.Documents.Span;$e.TextDecorations=[System.Windows.TextDecorations]::Strikethrough;break}
        'code' {$e=New-Object System.Windows.Documents.Span;$e.FontFamily=$mono;break}
        'a' {
            $u=$n.GetAttribute('href')
            if(-not (ValidUrl $u)){throw 'Неподдерживаемая ссылка.'}
            $e=New-Object System.Windows.Documents.Hyperlink
            $e.NavigateUri=New-Object System.Uri($u)
            break
        }
        'br' {$inlines.Add((New-Object System.Windows.Documents.LineBreak));return}
        default {throw ("Неподдерживаемое оформление: "+$n.Name)}
    }
    foreach($child in $n.ChildNodes){ImportNode $child $e.Inlines}
    $inlines.Add($e)
}
function ImportMessage([string]$html) {
    $doc=New-Object System.Windows.Documents.FlowDocument
    $doc.FontFamily=$normal;$doc.FontSize=16;$doc.PagePadding=New-Object System.Windows.Thickness(12)
    $p=New-Object System.Windows.Documents.Paragraph
    $p.Margin=New-Object System.Windows.Thickness(0)
    $xml=New-Object System.Xml.XmlDocument
    $xml.PreserveWhitespace=$true;$xml.XmlResolver=$null
    $xml.LoadXml('<root>'+$html+'</root>')
    foreach($node in $xml.DocumentElement.ChildNodes){ImportNode $node $p.Inlines}
    $doc.Blocks.Add($p)
    return $doc
}
function ExportInlines($inlines,[bool]$insideLink=$false) {
    $sb=New-Object System.Text.StringBuilder
    foreach($n in $inlines){
        if($n -is [System.Windows.Documents.LineBreak]){[void]$sb.Append([char]10);continue}
        if($n -is [System.Windows.Documents.Hyperlink]){
            $url=$n.NavigateUri.OriginalString
            if(-not (ValidUrl $url)){throw 'Проверьте ссылку.'}
            $v=ExportInlines $n.Inlines $true
            if($v -ne ''){[void]$sb.Append('<a href="'+(EscapeHtml $url)+'">'+$v+'</a>')}
            continue
        }
        if($n -is [System.Windows.Documents.Span]){
            [void]$sb.Append((ExportInlines $n.Inlines $insideLink));continue
        }
        if($n -isnot [System.Windows.Documents.Run]){throw 'Поддерживается только текст.'}
        $v=EscapeHtml $n.Text
        if($v -eq ''){continue}
        if($n.FontFamily.Source -eq 'Consolas'){
            if($insideLink){throw 'Моноширинный код нельзя объединять со ссылкой. Снимите одно оформление.'}
            $v='<code>'+$v+'</code>'
        }else{
            if($n.FontWeight.ToOpenTypeWeight() -ge 600){$v='<b>'+$v+'</b>'}
            if($n.FontStyle -eq [System.Windows.FontStyles]::Italic -or $n.FontStyle -eq [System.Windows.FontStyles]::Oblique){$v='<i>'+$v+'</i>'}
            $decorations=@($n.TextDecorations)
            if(-not $insideLink -and ($decorations | Where-Object Location -eq 'Underline')){$v='<u>'+$v+'</u>'}
            if($decorations | Where-Object Location -eq 'Strikethrough'){$v='<s>'+$v+'</s>'}
        }
        [void]$sb.Append($v)
    }
    # Consecutive code runs remain one entity (one tappable coupon).
    return $sb.ToString().Replace('</code><code>','')
}
function ExportMessage($doc){
    $parts=New-Object 'System.Collections.Generic.List[string]'
    foreach($block in $doc.Blocks){
        if($block -isnot [System.Windows.Documents.Paragraph]){throw 'Поддерживаются только обычные абзацы.'}
        $parts.Add((ExportInlines $block.Inlines))
    }
    return [string]::Join([string][char]10,$parts)
}
function WriteResult([string]$s) {
    $tmp=$ResultFile+'.writing'
    [IO.File]::WriteAllText($tmp,$s,$utf8)
    if([IO.File]::Exists($ResultFile)){[IO.File]::Delete($ResultFile)}
    [IO.File]::Move($tmp,$ResultFile)
}
function FindLink($position){
    $p=$position.Parent
    while($p -is [System.Windows.Documents.Inline]){
        if($p -is [System.Windows.Documents.Hyperlink]){return $p}
        $p=$p.Parent
    }
    return $null
}
function RemoveLink($link){
    if(-not $link){return}
    $parent=$link.Parent
    if($parent -isnot [System.Windows.Documents.Paragraph] -and $parent -isnot [System.Windows.Documents.Span]){return}
    $span=New-Object System.Windows.Documents.Span
    $parent.Inlines.InsertBefore($link,$span)
    while($link.Inlines.FirstInline){
        $child=$link.Inlines.FirstInline
        $link.Inlines.Remove($child)
        $span.Inlines.Add($child)
    }
    $parent.Inlines.Remove($link)
}
function LoadEditor([string]$initial){
    $doc=ImportMessage $initial
    $xaml=@"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Title="Редактор сообщения Telegram" Width="760" Height="570" MinWidth="580" MinHeight="420" WindowStartupLocation="CenterScreen" Background="#F4F6F9" FontFamily="Segoe UI" FontSize="13">
 <DockPanel Margin="16">
  <StackPanel DockPanel.Dock="Top">
   <TextBlock Name="Heading" Text="Сообщение" FontSize="23" FontWeight="SemiBold" Foreground="#16243B"/>
   <TextBlock Text="Пишите как обычно. Выделите текст, затем нажмите кнопку оформления." Margin="0,6,0,10" Foreground="#46556C" TextWrapping="Wrap"/>
   <WrapPanel Margin="0,0,0,8">
    <Button Name="Bold" Content="Жирный" FontWeight="Bold" Focusable="False" Padding="12,7" Margin="0,0,5,0"/>
    <Button Name="Italic" Content="Курсив" FontStyle="Italic" Focusable="False" Padding="12,7" Margin="0,0,5,0"/>
    <Button Name="Underline" Content="Подчеркнуть" Focusable="False" Padding="12,7" Margin="0,0,5,0"/>
    <Button Name="Code" Content="Копируемый текст" ToolTip="Моноширинное оформление Telegram" Focusable="False" Padding="12,7" Margin="0,0,5,0"/>
    <Button Name="Emoji" Content="😊 Эмодзи" Focusable="False" Padding="12,7" Margin="0,0,5,0"/>
    <Button Name="Link" Content="🔗 Ссылка" Focusable="False" Padding="12,7" Margin="0,0,5,0"/>
    <Button Name="Unlink" Content="Убрать ссылку" Focusable="False" Padding="8,7" Margin="0,0,5,0"/>
    <Button Name="Clear" Content="Сброс стиля" Focusable="False" Padding="8,7"/>
   </WrapPanel>
  </StackPanel>
  <StackPanel DockPanel.Dock="Bottom" Margin="0,12,0,0">
   <TextBlock Name="Info" Text="Enter — новая строка. Два Enter — пустая строка." Foreground="#46556C" TextWrapping="Wrap" Margin="0,0,0,10"/>
   <TextBlock Name="Count" Foreground="#46556C" Margin="0,0,0,8"/>
   <StackPanel Orientation="Horizontal" HorizontalAlignment="Right">
    <Button Name="Cancel" Content="Отмена" Padding="18,9" Margin="0,0,9,0"/>
    <Button Name="Save" Content="Сохранить в OBS" Background="#2687E4" Foreground="White" FontWeight="SemiBold" Padding="18,9"/>
   </StackPanel>
  </StackPanel>
  <RichTextBox Name="Editor" VerticalScrollBarVisibility="Auto" AcceptsTab="False" BorderBrush="#CBD5E1" BorderThickness="1" Background="White" SpellCheck.IsEnabled="False"/>
 </DockPanel>
</Window>
"@
    $reader=New-Object System.Xml.XmlNodeReader([xml]$xaml)
    $win=[Windows.Markup.XamlReader]::Load($reader)
    $box=$win.FindName('Editor');$box.Document=$doc
    $win.FindName('Heading').Text=if($Title -eq 'end'){'Сообщение об окончании эфира'}else{'Сообщение о начале эфира'}
    $win.FindName('Bold').add_Click({[System.Windows.Documents.EditingCommands]::ToggleBold.Execute($null,$box);$box.Focus()|Out-Null})
    $win.FindName('Italic').add_Click({[System.Windows.Documents.EditingCommands]::ToggleItalic.Execute($null,$box);$box.Focus()|Out-Null})
    $win.FindName('Underline').add_Click({[System.Windows.Documents.EditingCommands]::ToggleUnderline.Execute($null,$box);$box.Focus()|Out-Null})
    $win.FindName('Code').add_Click({
        $sel=$box.Selection
        if($sel.IsEmpty){[System.Windows.MessageBox]::Show('Сначала выделите купон или текст.','Код')|Out-Null;return}
        if((FindLink $sel.Start) -or (FindLink $sel.End)){[System.Windows.MessageBox]::Show('Сначала уберите ссылку с выделенного текста.','Код')|Out-Null;return}
        $current=$sel.GetPropertyValue([System.Windows.Documents.TextElement]::FontFamilyProperty)
        if($current -is [System.Windows.Media.FontFamily] -and $current.Source -eq 'Consolas'){$sel.ApplyPropertyValue([System.Windows.Documents.TextElement]::FontFamilyProperty,$normal)}
        else{
            $sel.ApplyPropertyValue([System.Windows.Documents.TextElement]::FontFamilyProperty,$mono)
            $sel.ApplyPropertyValue([System.Windows.Documents.TextElement]::FontWeightProperty,[System.Windows.FontWeights]::Normal)
            $sel.ApplyPropertyValue([System.Windows.Documents.TextElement]::FontStyleProperty,[System.Windows.FontStyles]::Normal)
            $sel.ApplyPropertyValue([System.Windows.Documents.Inline]::TextDecorationsProperty,$null)
        }
        $box.Focus()|Out-Null
    })
    $win.FindName('Link').add_Click({
        $sel=$box.Selection
        if($sel.IsEmpty){[System.Windows.MessageBox]::Show('Выделите текст ссылки.','Ссылка')|Out-Null;return}
        if($sel.Text.Contains([char]10)){[System.Windows.MessageBox]::Show('Выберите текст одной строки.','Ссылка')|Out-Null;return}
        $start=$sel.Start;$end=$sel.End
        $existing=FindLink $start
        $old=if($existing){$existing.NavigateUri.OriginalString}else{'https://'}
        $u=[Microsoft.VisualBasic.Interaction]::InputBox('Вставьте адрес ссылки:','Ссылка',$old)
        if(-not $u){return}
        if(-not (ValidUrl $u)){[System.Windows.MessageBox]::Show('Введите полный адрес http://, https:// или tg://.','Ссылка')|Out-Null;return}
        try{
            if($existing){$existing.NavigateUri=New-Object System.Uri($u)}
            else{
                $sel.ApplyPropertyValue([System.Windows.Documents.TextElement]::FontFamilyProperty,$normal)
                $link=New-Object System.Windows.Documents.Hyperlink($start,$end)
                $link.NavigateUri=New-Object System.Uri($u)
            }
        }catch{[System.Windows.MessageBox]::Show('Выберите один непрерывный фрагмент без других ссылок.','Ссылка')|Out-Null}
        $box.Focus()|Out-Null
    })
    $win.FindName('Unlink').add_Click({
        $l=FindLink $box.Selection.Start
        if(-not $l){$l=FindLink $box.Selection.End}
        if($l){RemoveLink $l}else{[System.Windows.MessageBox]::Show('Поставьте курсор внутри ссылки.','Ссылка')|Out-Null}
        $box.Focus()|Out-Null
    })
    $win.FindName('Clear').add_Click({
        $s=$box.Selection
        if(-not $s.IsEmpty){
            $s.ApplyPropertyValue([System.Windows.Documents.TextElement]::FontFamilyProperty,$normal)
            $s.ApplyPropertyValue([System.Windows.Documents.TextElement]::FontWeightProperty,[System.Windows.FontWeights]::Normal)
            $s.ApplyPropertyValue([System.Windows.Documents.TextElement]::FontStyleProperty,[System.Windows.FontStyles]::Normal)
            $s.ApplyPropertyValue([System.Windows.Documents.Inline]::TextDecorationsProperty,$null)
        }
        $box.Focus()|Out-Null
    })

    # A local Unicode emoji palette; no Telegram account or network is needed.
    $emojiPopup=New-Object System.Windows.Controls.Primitives.Popup
    $emojiPopup.PlacementTarget=$win.FindName('Emoji')
    $emojiPopup.Placement=[System.Windows.Controls.Primitives.PlacementMode]::Bottom
    $emojiPopup.StaysOpen=$false
    $emojiPopup.AllowsTransparency=$true
    $emojiShell=New-Object System.Windows.Controls.Border
    $emojiShell.Background=[System.Windows.Media.Brushes]::White
    $emojiShell.BorderBrush=[System.Windows.Media.Brushes]::LightGray
    $emojiShell.BorderThickness=New-Object System.Windows.Thickness(1)
    $emojiShell.CornerRadius=New-Object System.Windows.CornerRadius(10)
    $emojiShell.Padding=New-Object System.Windows.Thickness(9)
    $emojiScroller=New-Object System.Windows.Controls.ScrollViewer
    $emojiScroller.MaxHeight=420
    $emojiScroller.VerticalScrollBarVisibility=[System.Windows.Controls.ScrollBarVisibility]::Auto
    $emojiPanel=New-Object System.Windows.Controls.StackPanel
    $emojiPanel.Width=400
    $groups=[ordered]@{
        'Смайлики'='😀 😃 😄 😁 😆 😅 😂 🤣 😊 🙂 🙃 😉 😍 🤩 😎 🥹 😭 😱 😡 🤔 😏 😴'
        'Жесты'='👍 👎 👏 🙌 🤝 ✌️ 🤟 🤘 💪 👋 🙏 👌 🫶 👀'
        'Сердца'='❤️ 🧡 💛 💚 💙 💜 🖤 🤍 🤎 💖 💕 💘 💔'
        'Стрим и игры'='🔴 🟢 🎮 🕹️ 🎧 🎤 🎬 📺 🎥 🏆 🥇 🔥 ⚡ 💥 🎯'
        'Знаки и предметы'='✅ ❌ ❗ ❓ ⭐ ✨ 🚀 📢 🔔 🎉 🎁 🪙 💰 🎟️ 🔗 📌 📅 ⏰'
        'Еда и другое'='☕ 🍕 🍔 🍿 🐱 🐶 🦊 🐻 💀 👻 🌙 ☀️ ❄️ 🌈'
    }
    # Colored previews: Twemoji (Twitter, Inc. and other contributors), v14.0.2.
    # Artwork CC BY 4.0: https://creativecommons.org/licenses/by/4.0/
    # Source: https://github.com/twitter/twemoji/tree/v14.0.2/assets/72x72
    # Images resized to 24px, quantized and packed in a local sprite. Actual inserted characters remain Unicode.
    $emojiBytes=[Convert]::FromBase64String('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')
    $emojiStream=New-Object System.IO.MemoryStream(,$emojiBytes)
    $emojiBitmap=New-Object System.Windows.Media.Imaging.BitmapImage
    $emojiBitmap.BeginInit()
    $emojiBitmap.CacheOption=[System.Windows.Media.Imaging.BitmapCacheOption]::OnLoad
    $emojiBitmap.StreamSource=$emojiStream
    $emojiBitmap.EndInit()
    $emojiBitmap.Freeze()
    $emojiStream.Dispose()

    # Platform color shortcuts use standard emoji (not custom Telegram emoji).
    $platformLabel=New-Object System.Windows.Controls.TextBlock
    $platformLabel.Text='Площадки — цветные обозначения'
    $platformLabel.FontWeight=[System.Windows.FontWeights]::SemiBold
    $platformLabel.Margin=New-Object System.Windows.Thickness(4,5,0,3)
    [void]$emojiPanel.Children.Add($platformLabel)
    $platformRow=New-Object System.Windows.Controls.WrapPanel
    foreach($platform in @(
        @{Name='Twitch';Glyph='🟣';Color='#9146FF'},
        @{Name='YouTube';Glyph='🔴';Color='#FF0033'},
        @{Name='Kick';Glyph='🟢';Color='#53D769'}
    )){
        $pb=New-Object System.Windows.Controls.Button
        $pb.Tag=$platform.Glyph
        $pb.ToolTip=('Вставить обозначение '+$platform.Name+' (обычный эмодзи)')
        $pb.Focusable=$false
        $pb.Padding=New-Object System.Windows.Thickness(7,4,7,4)
        $pb.Margin=New-Object System.Windows.Thickness(3)
        $ps=New-Object System.Windows.Controls.StackPanel
        $ps.Orientation=[System.Windows.Controls.Orientation]::Horizontal
        $dot=New-Object System.Windows.Shapes.Ellipse
        $dot.Width=14;$dot.Height=14
        $dot.Fill=(New-Object System.Windows.Media.BrushConverter).ConvertFromString($platform.Color)
        $dot.Margin=New-Object System.Windows.Thickness(0,0,5,0)
        $dot.VerticalAlignment=[System.Windows.VerticalAlignment]::Center
        $caption=New-Object System.Windows.Controls.TextBlock
        $caption.Text=$platform.Name
        [void]$ps.Children.Add($dot);[void]$ps.Children.Add($caption)
        $pb.Content=$ps
        $pb.add_Click({
            param($sender,$eventArgs)
            $box.Selection.Text=[string]$sender.Tag
            $box.CaretPosition=$box.Selection.End
            $emojiPopup.IsOpen=$false
            [void]$box.Focus()
        })
        [void]$platformRow.Children.Add($pb)
    }
    [void]$emojiPanel.Children.Add($platformRow)
    $emojiIndex=0
    foreach($group in $groups.GetEnumerator()){
        $label=New-Object System.Windows.Controls.TextBlock
        $label.Text=$group.Key
        $label.FontWeight=[System.Windows.FontWeights]::SemiBold
        $label.Margin=New-Object System.Windows.Thickness(4,5,0,3)
        [void]$emojiPanel.Children.Add($label)
        $row=New-Object System.Windows.Controls.WrapPanel
        foreach($glyph in $group.Value.Split(' ')){
            $b=New-Object System.Windows.Controls.Button
            $b.Tag=$glyph
            $b.ToolTip=$glyph
            $rect=New-Object System.Windows.Int32Rect((($emojiIndex % 12)*24),([math]::Floor($emojiIndex/12)*24),24,24)
            $crop=New-Object System.Windows.Media.Imaging.CroppedBitmap($emojiBitmap,$rect)
            $image=New-Object System.Windows.Controls.Image
            $image.Source=$crop;$image.Width=24;$image.Height=24
            $b.Content=$image
            $emojiIndex++
            $b.FontFamily=New-Object System.Windows.Media.FontFamily('Segoe UI Emoji')
            $b.FontSize=22;$b.Width=35;$b.Height=34
            $b.Padding=New-Object System.Windows.Thickness(0)
            $b.Margin=New-Object System.Windows.Thickness(2)
            $b.Focusable=$false
            $b.add_Click({
                param($sender,$eventArgs)
                $box.Selection.Text=[string]$sender.Tag
                $box.CaretPosition=$box.Selection.End
                $emojiPopup.IsOpen=$false
                [void]$box.Focus()
            })
            [void]$row.Children.Add($b)
        }
        [void]$emojiPanel.Children.Add($row)
    }
    $emojiScroller.Content=$emojiPanel
    $emojiShell.Child=$emojiScroller
    $emojiPopup.Child=$emojiShell
    $win.FindName('Emoji').add_Click({$emojiPopup.IsOpen=-not $emojiPopup.IsOpen})

    $count=$win.FindName('Count')
    $update={
      $t=(New-Object System.Windows.Documents.TextRange($box.Document.ContentStart,$box.Document.ContentEnd)).Text
      $n=$t.TrimEnd([char]13,[char]10).Length
      $count.Text="$n символов · для картинки/GIF до 1024, для текста до 4096"
    }
    $box.add_TextChanged($update); & $update
    # Paste plain text, so browser/Word formatting is not imported accidentally.
    [System.Windows.DataObject]::AddPastingHandler($box,{
        param($sender,$eventArgs)
        if($eventArgs.DataObject.GetDataPresent([System.Windows.DataFormats]::UnicodeText)){
            $eventArgs.FormatToApply=[System.Windows.DataFormats]::UnicodeText
        }else{$eventArgs.CancelCommand()}
    })
    $script:saved=$false
    $win.FindName('Save').add_Click({
        try{
            $out=ExportMessage $box.Document
            $t=(New-Object System.Windows.Documents.TextRange($box.Document.ContentStart,$box.Document.ContentEnd)).Text.TrimEnd([char]13,[char]10)
            if($t.Length -gt 4096){throw 'Сообщение превышает 4096 символов.'}
            WriteResult ('OK'+[char]10+$out)
            $script:saved=$true;$win.Close()
        }catch{[System.Windows.MessageBox]::Show($_.Exception.Message,'Не удалось сохранить')|Out-Null}
    })
    $win.FindName('Cancel').add_Click({$win.Close()})
    $win.add_Closed({if(-not $script:saved){WriteResult 'CANCEL'}})
    $win.add_Loaded({$box.Focus()|Out-Null})
    if($SelfTest){return @{Window=$win;Box=$box}}
    [void]$win.ShowDialog()
}
try {
    if($SelfTest){
        $sample='<b>🔴 ЭФИР</b>'+[char]10+'<a href="https://example.com"><b>Добро пожаловать</b></a>'+[char]10+[char]10+'Купон: <code>DEMO10</code>'
        $d=ImportMessage $sample
        $out=ExportMessage $d
        if($out -notmatch '<code>DEMO10</code>' -or $out -notmatch 'https://example.com' -or $out -notmatch 'Добро пожаловать' -or -not $out.Contains(([string][char]10+[char]10))){throw "Roundtrip failed: $out"}
        $ui=LoadEditor $sample
        if(-not $ui.Box){throw 'Editor did not initialize.'}
        Write-Output $out
        exit 0
    }
    $initial=[IO.File]::ReadAllText($InputFile,$utf8)
    LoadEditor $initial
}catch{
    if($SelfTest){throw}
    try{WriteResult ('ERROR'+[char]10+$_.Exception.Message)}catch{}
    [System.Windows.MessageBox]::Show("Не удалось открыть редактор. Сообщение не изменено."+[char]10+$_.Exception.Message,'LSN 0.6')|Out-Null
}
]===]

local function write_named_temp(data, extension)
    local p=temp_path()
    if not p then return nil end
    p=p..extension
    local f=io.open(p,"wb")
    if not f then return nil end
    local ok=f:write(data)
    local closed=f:close()
    if not ok or not closed then os.remove(p);return nil end
    return p
end
local function read_file(p)
    local f=io.open(p,"rb")
    if not f then return nil end
    local s=f:read("*a");f:close();return s
end
local function cleanup_editor()
    if not active_editor then return end
    for _,p in ipairs({active_editor.input,active_editor.result,active_editor.ps}) do
        if p then os.remove(p) end
    end
    active_editor=nil
    obs.timer_remove(poll_editor)
end
function poll_editor()
    if not active_editor then return end
    local data=read_file(active_editor.result)
    if not data or data=="" then return end
    local prefix=active_editor.prefix
    if data:sub(1,3)=="OK\n" then
        local message=data:sub(4)
        if prefix=="start" then start_html=message else end_html=message end
        if editor_settings then
            obs.obs_data_set_string(editor_settings,prefix.."_rich_html",message)
            obs.obs_data_set_bool(editor_settings,prefix.."_rich_ready",true)
        end
        obs.script_log(obs.LOG_INFO,"LSN 0.6: сообщение сохранено.")
        cleanup_editor()
        if obs.obs_frontend_save then obs.obs_frontend_save() end
    elseif data=="CANCEL" then cleanup_editor()
    elseif data:sub(1,6)=="ERROR\n" then
        obs.script_log(obs.LOG_WARNING,"LSN 0.6: редактор не открылся, текст сохранён без изменений.")
        cleanup_editor()
    end
end
local function open_editor(prefix)
    if not windows then return false end
    if active_editor then
        obs.script_log(obs.LOG_WARNING,"LSN: сначала закройте открытый редактор.")
        return false
    end
    local msg=prefix=="start" and start_html or end_html
    local ps=write_named_temp("\239\187\191"..editor_source,".ps1")
    local inp=write_named_temp(msg,".txt")
    local out=temp_path()
    if out then out=out..".result";os.remove(out) end
    local qp,qi,qo=ps and shell_quote(ps),inp and shell_quote(inp),out and shell_quote(out)
    if not qp or not qi or not qo then
        if ps then os.remove(ps) end
        if inp then os.remove(inp) end
        obs.script_log(obs.LOG_WARNING,"LSN: не удалось подготовить редактор.")
        return false
    end
    active_editor={prefix=prefix,ps=ps,input=inp,result=out}
    obs.timer_add(poll_editor,500)
    local title=prefix
    -- Only this generated, local script is executed; policy is not changed globally.
    local command='start "" /B powershell.exe -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File '..qp..' -InputFile '..qi..' -ResultFile '..qo..' -Title '..shell_quote(title)
    os.execute(command)
    return false
end

local function migrate_message(s,prefix)
    if obs.obs_data_get_bool(s,prefix.."_rich_ready") then
        return obs.obs_data_get_string(s,prefix.."_rich_html")
    end
    local value
    if obs.obs_data_get_bool(s,prefix.."_editor_ready") then
        value=read_editor(s,prefix)
    else
        value=obs.obs_data_get_string(s,prefix.."_message")
    end
    if prefix=="start" then
        if value=="" then value="<b>🔴 ЭФИР НАЧАЛСЯ!</b>\n🎮 Добро пожаловать на трансляцию!" end
        -- Convert only an unformatted standalone coupon value, preserving other content.
        value=value:gsub("(Купон:[ \t]*)([A-Za-z0-9_%-]+)([^\n<>]*)",function(a,b,c)
            if c=="" or c:match("^[ \t]*$") then return a.."<code>"..b.."</code>"..c end
            return a..b..c
        end)
    end
    obs.obs_data_set_string(s,prefix.."_rich_html",value)
    obs.obs_data_set_bool(s,prefix.."_rich_ready",true)
    return value
end

-- Optional category lookup. DecAPI receives only a validated public Twitch login.
local category_enabled=false
local title_enabled=false
local metadata_mode,manual_category,manual_title="twitch","",""
local twitch_channel=""
local category_status="Данные трансляции ещё не проверены"
local function get_twitch_category(kind)
    kind=kind=="title" and "title" or "game"
    local name=twitch_channel:match("^%s*(.-)%s*$"):gsub("^@",""):lower()
    if #name<1 or #name>25 or not name:match("^[a-z0-9_]+$") then return nil end
    local config="url = "..config_value("https://decapi.me/twitch/"..kind.."/"..name).."\n"
        .."write-out = "..config_value("\n__LSN_HTTP__%{http_code}").."\n"
    local cfg=write_temp(config)
    local q=cfg and shell_quote(cfg)
    if not q then if cfg then os.remove(cfg) end;return nil end
    local cmd=(windows and "curl.exe" or "curl").." --fail --silent --connect-timeout 2 --max-time 4 --max-filesize 1024 --config "..q
    local ok,h=pcall(io.popen,cmd)
    local result
    if ok and h then result=h:read("*a");h:close() end
    os.remove(cfg)
    if not result or #result>1100 then return nil end
    local category=result:match("^(.-)\n__LSN_HTTP__200%s*$")
    if not category then return nil end
    category=category:match("^%s*(.-)%s*$")
    local lower=category:lower()
    if category=="" or #category>(kind=="title" and 768 or 256) or category:find("[%c]") or lower:find("^<html") or lower:find("^<!doctype") or lower:find("^error") or lower:find("^user not found") or lower:find("^user does not exist") or lower:find("^channel not found") or lower:find("^no game") or lower:find("^not playing") or lower:find("^this channel") or lower:find("^no category") then return nil end
    return category
end


local function manual_metadata(s,maxlen)
    s=(s or ""):gsub("[\r\n\t]"," "):match("^%s*(.-)%s*$")
    if s=="" or #s>maxlen or s:find("[%c]") then return nil end
    return s
end
local function stream_metadata(kind)
    if metadata_mode=="manual" then
        return kind=="title" and manual_metadata(manual_title,768) or
            (kind~="title" and manual_metadata(manual_category,256) or nil)
    end
    return get_twitch_category(kind)
end

local function start_with_category()
    if start_html=="" or (not category_enabled and not title_enabled) then return start_html end
    local header={}
    if title_enabled then
        local title=stream_metadata("title")
        if title then
            header[#header+1]="<b>📺 "..html(title).."</b>"
        else
            obs.script_log(obs.LOG_WARNING,"LSN: название стрима не получено.")
        end
    end
    if category_enabled then
        local category=stream_metadata("game")
        if category then
            header[#header+1]="<b>🎮 Категория: "..html(category).."</b>"
        else
            obs.script_log(obs.LOG_WARNING,"LSN: категория не получена.")
        end
    end
    if #header==0 then return start_html end
    return table.concat(header,"\n\n").."\n\n"..start_html
end

-- Take one screenshot of OBS's program output (not the desktop).
-- OBS saves the shot in its normal screenshot/recording directory.
local pending_frame
local function screenshot_supported()
    return type(obs.obs_frontend_take_screenshot)=="function"
       and type(obs.obs_frontend_get_last_screenshot)=="function"
       and obs.OBS_FRONTEND_EVENT_SCREENSHOT_TAKEN~=nil
end
local frame_timeout
local capture_frame
local function cancel_frame()
    if pending_frame then
        obs.timer_remove(capture_frame)
        obs.timer_remove(frame_timeout)
        pending_frame=nil
    end
end
local function still_valid(p)
    return p and p.chat==chat and p.token==token and p.mode==media_mode
       and (p.test or (enable_start and (not obs.obs_frontend_streaming_active or obs.obs_frontend_streaming_active())))
end
local function finish_frame(path)
    local p=pending_frame
    local ok=still_valid(p)
    cancel_frame()
    if not ok then return end
    if p.preview then
        obs.script_log(path and obs.LOG_INFO or obs.LOG_WARNING,path and "LSN: тестовый кадр OBS сохранён (без отправки)." or "LSN: тестовый кадр не получен.")
        return
    end
    if not path or path=="" then
        obs.script_log(obs.LOG_WARNING,"LSN: не удалось получить кадр OBS; анонс отправляется текстом.")
        path=""
    end
    send(start_with_category(),true,path)
end
frame_timeout=function()
    finish_frame(nil)
end
capture_frame=function()
    obs.timer_remove(capture_frame)
    local p=pending_frame
    if not still_valid(p) then cancel_frame();return end
    local ok,old=pcall(obs.obs_frontend_get_last_screenshot)
    p.previous=ok and old or ""
    p.waiting=true
    obs.timer_add(frame_timeout,12000)
    if not pcall(obs.obs_frontend_take_screenshot) then
        finish_frame(nil)
    end
end
local function begin_start(test)
    cancel_frame()
    if not test and not enable_start then return end
    if media_mode~="frame" then
        send(start_with_category(),true,media_mode=="none" and "" or media_path)
        return
    end
    if not screenshot_supported() then
        obs.script_log(obs.LOG_WARNING,"LSN: случайный кадр требует OBS 29 или новее.")
        send(start_with_category(),true,"")
        return
    end
    pending_frame={chat=chat,token=token,mode=media_mode,test=test,waiting=false}
    local delay=test and 1 or math.random(5,20)
    obs.script_log(obs.LOG_INFO,"LSN: случайный кадр через "..delay.." сек.")
    obs.timer_add(capture_frame,delay*1000)
end
local function preview_frame()
    if pending_frame or (obs.obs_frontend_streaming_active and obs.obs_frontend_streaming_active()) then
        obs.script_log(obs.LOG_WARNING,"LSN: проверка кадра доступна вне эфира.");return false
    end
    if not screenshot_supported() then obs.script_log(obs.LOG_WARNING,"LSN: требуется OBS 29 или новее.");return false end
    pending_frame={chat=chat,token=token,mode=media_mode,test=true,preview=true,waiting=false}
    capture_frame()
    return false
end
local function on_event(event)
    poll_editor()
    if event==obs.OBS_FRONTEND_EVENT_STREAMING_STARTED then
        if enable_start then begin_start(false) end
    elseif event==obs.OBS_FRONTEND_EVENT_STREAMING_STOPPED then
        cancel_frame()
        if delete_start then delete_previous() end
        if enable_end then send(end_html,false) end
    elseif screenshot_supported() and event==obs.OBS_FRONTEND_EVENT_SCREENSHOT_TAKEN then
        local p=pending_frame
        if p and p.waiting then
            local ok,path=pcall(obs.obs_frontend_get_last_screenshot)
            if ok and type(path)=="string" and path~="" and path~=p.previous and media_method(path) then
                local f=io.open(path,"rb")
                if f then f:close();finish_frame(path) else finish_frame(nil) end
            end
        end
    end
end

function script_defaults(s)
    obs.obs_data_set_default_string(s,"start_media_mode","file")
    obs.obs_data_set_default_bool(s,"enable_start",false)
    obs.obs_data_set_default_bool(s,"enable_end",false)
    obs.obs_data_set_default_bool(s,"delete_start_message",false)
    obs.obs_data_set_default_bool(s,"include_twitch_category",false)
    obs.obs_data_set_default_bool(s,"include_twitch_title",false)
    obs.obs_data_set_default_string(s,"metadata_mode","twitch")
    for _,p in ipairs(prefixes) do obs.obs_data_set_default_int(s,p.."_rows",1) end
end
function script_update(s)
    token=obs.obs_data_get_string(s,"bot_token")
    chat=obs.obs_data_get_string(s,"chat_id")
    media_path=obs.obs_data_get_string(s,"start_media")
    local mode=obs.obs_data_get_string(s,"start_media_mode")
    media_mode=(mode=="none" or mode=="frame") and mode or "file"
    category_enabled=obs.obs_data_get_bool(s,"include_twitch_category")
    title_enabled=obs.obs_data_get_bool(s,"include_twitch_title")
    metadata_mode=obs.obs_data_get_string(s,"metadata_mode")=="manual" and "manual" or "twitch"
    manual_category=obs.obs_data_get_string(s,"manual_category")
    manual_title=obs.obs_data_get_string(s,"manual_title")
    twitch_channel=obs.obs_data_get_string(s,"twitch_channel")
    enable_start=obs.obs_data_get_bool(s,"enable_start")
    enable_end=obs.obs_data_get_bool(s,"enable_end")
    delete_start=obs.obs_data_get_bool(s,"delete_start_message")
    if pending_delete and (not delete_start or not sent_start or chat~=sent_start.chat or token~=sent_start.token) then
        cancel_delete_retry()
        sent_start=nil
    end
    start_html=migrate_message(s,"start")
    end_html=migrate_message(s,"end")
    obs.obs_data_addref(s)
    if editor_settings then obs.obs_data_release(editor_settings) end
    editor_settings=s
end
function script_save(s)
    if editor_settings then
        obs.obs_data_set_string(s,"start_rich_html",start_html)
        obs.obs_data_set_string(s,"end_rich_html",end_html)
        obs.obs_data_set_bool(s,"start_rich_ready",true)
        obs.obs_data_set_bool(s,"end_rich_ready",true)
    end
end
function script_load(settings)
    math.randomseed(os.time())
    script_update(settings)
    obs.obs_frontend_add_event_callback(on_event)
end
function script_unload()
    cancel_delete_retry()
    cancel_frame()
    obs.obs_frontend_remove_event_callback(on_event)
    if active_editor then cleanup_editor() end
    if editor_settings then obs.obs_data_release(editor_settings);editor_settings=nil end
end
function script_properties()
    local p=obs.obs_properties_create()
    obs.obs_properties_add_text(p,"developer_credits",[[<b>Разработчики</b><br>Автор: <a href="https://t.me/RJdesidia_Stream">RJDesidia</a> &nbsp;·&nbsp; Доработка: <a href="https://t.me/ImVs_Ky">Vs_Ky</a>]],obs.OBS_TEXT_INFO)
    obs.obs_properties_add_text(p,"intro","1. Подключите бота и канал. 2. Откройте редактор текста. 3. При желании выберите картинку или GIF.",obs.OBS_TEXT_INFO)
    obs.obs_properties_add_text(p,"bot_token","Токен бота",obs.OBS_TEXT_PASSWORD)
    obs.obs_properties_add_text(p,"chat_id","ID канала или @имя",obs.OBS_TEXT_PASSWORD)
    obs.obs_properties_add_bool(p,"enable_start","Отправлять при начале эфира")
    obs.obs_properties_add_bool(p,"delete_start_message","Удалять анонс после эфира")
    local pick=obs.obs_properties_add_list(p,"start_media_mode","Медиа для анонса",obs.OBS_COMBO_TYPE_LIST,obs.OBS_COMBO_FORMAT_STRING)
    obs.obs_property_list_add_string(pick,"Свой файл (картинка / GIF)","file")
    obs.obs_property_list_add_string(pick,"Случайный кадр текущего стрима (OBS 29+)","frame")
    obs.obs_property_list_add_string(pick,"Без картинки","none")
    obs.obs_property_set_long_description(pick,"Случайный кадр: через 5–20 секунд после старта. Берётся только выход OBS, снимок сохраняется в обычную папку снимков OBS. Если кадр недоступен, отправится текст.")
    obs.obs_properties_add_button(p,"preview_frame","Проверить кадр OBS (без отправки)",function() return preview_frame() end)
    local f=obs.obs_properties_add_path(p,"start_media","Картинка или GIF (необязательно)",obs.OBS_PATH_FILE,"Картинки и GIF (*.jpg *.jpeg *.png *.gif)",nil)
    obs.obs_property_set_long_description(f,"Используется только в режиме «Свой файл». Если пусто, отправится текст.")
    if windows then
        obs.obs_properties_add_button(p,"edit_start","✏ Редактировать сообщение о начале",function() return open_editor("start") end)
    else
        obs.obs_properties_add_text(p,"start_rich_html","Сообщение о начале (HTML)",obs.OBS_TEXT_MULTILINE)
    end

    local md=obs.obs_properties_add_list(p,"metadata_mode","Источник данных трансляции",obs.OBS_COMBO_TYPE_LIST,obs.OBS_COMBO_FORMAT_STRING)
    obs.obs_property_list_add_string(md,"Автоматически — Twitch","twitch")
    obs.obs_property_list_add_string(md,"Вручную — YouTube, Kick, другие","manual")
    obs.obs_properties_add_bool(p,"include_twitch_category","Добавлять категорию к анонсу")
    obs.obs_properties_add_bool(p,"include_twitch_title","Добавлять название трансляции")
    local mc=obs.obs_properties_add_text(p,"manual_category","Категория / игра (вручную)",obs.OBS_TEXT_DEFAULT)
    local mt=obs.obs_properties_add_text(p,"manual_title","Название стрима (вручную)",obs.OBS_TEXT_DEFAULT)
    obs.obs_property_set_long_description(mc,"Для любой площадки в ручном режиме; пустое поле не добавляется.")
    obs.obs_property_set_long_description(mt,"Для любой площадки в ручном режиме; пустое поле не добавляется.")
    local tw=obs.obs_properties_add_text(p,"twitch_channel","Ник на Twitch",obs.OBS_TEXT_DEFAULT)
    obs.obs_property_set_long_description(tw,"Публичный ник Twitch. Категория и название определяются автоматически через DecAPI (кэш до 3 минут). Проверка вручную необязательна.")
    if obs.obs_property_set_visible and obs.obs_property_set_modified_callback then
        local function metadata_visibility(props,property,settings)
            local manual=obs.obs_data_get_string(settings,"metadata_mode")=="manual"
            for _,k in ipairs({"manual_category","manual_title","twitch_channel"}) do
                local prop=obs.obs_properties_get(props,k)
                if prop then obs.obs_property_set_visible(prop,(k=="twitch_channel" and not manual) or (k~="twitch_channel" and manual)) end
            end
            return true
        end
        obs.obs_property_set_visible(mc,metadata_mode=="manual")
        obs.obs_property_set_visible(mt,metadata_mode=="manual")
        obs.obs_property_set_visible(tw,metadata_mode~="manual")
        obs.obs_property_set_modified_callback(md,metadata_visibility)
    end
    obs.obs_properties_add_text(p,"category_status",category_status,obs.OBS_TEXT_INFO)
    obs.obs_properties_add_button(p,"check_category","Проверить категорию и название (без отправки)",function(props)
        local g=stream_metadata("game")
        local t=stream_metadata("title")
        category_status=(g and ("Категория: "..g) or "Категория не получена.").."\n"..(t and ("Название: "..t) or "Название не получено.")
        local info=obs.obs_properties_get(props,"category_status")
        if info and obs.obs_property_set_description then obs.obs_property_set_description(info,category_status) end
        obs.script_log(obs.LOG_INFO,category_status)
        return true
    end)

    obs.obs_properties_add_bool(p,"enable_end","Отправлять сообщение об окончании")
    if windows then
        obs.obs_properties_add_button(p,"edit_end","✏ Редактировать сообщение об окончании",function() return open_editor("end") end)
    else
        obs.obs_properties_add_text(p,"end_rich_html","Сообщение об окончании (HTML)",obs.OBS_TEXT_MULTILINE)
    end
    obs.obs_properties_add_text(p,"test_note","Тест отправляет настоящее сообщение в Telegram. Для случайного кадра снимок текущего выхода OBS делается даже без эфира.",obs.OBS_TEXT_INFO)
    obs.obs_properties_add_button(p,"test_start_button","Тест начала",function() poll_editor();begin_start(true);return false end)
    obs.obs_properties_add_button(p,"test_end_button","Тест окончания",function() poll_editor();send(end_html,false);return false end)
    return p
end
function script_description()
    return "Live Stream Notifications 0.6 · Telegram\nВ Windows откройте визуальный редактор, выделите текст и нажмите нужное оформление. Enter создаёт новую строку. Копируемый текст выделяется моноширинным шрифтом. Можно выбрать свой файл, случайный кадр эфира или текст без вложения."
end
