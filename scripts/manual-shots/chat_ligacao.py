# Figura chat-ligacao.png (Assistente: achar ligacao por dia/hora). Exige painel de teste em 127.0.0.1:8070 com dados de exemplo e IA simulada.
from playwright.sync_api import sync_playwright
with sync_playwright() as p:
  b=p.chromium.launch(channel='chromium',args=['--no-proxy-server']);g=b.new_page(viewport={'width':1100,'height':700},device_scale_factor=2)
  g.goto('http://127.0.0.1:8070/front_api/index.php?module=dashboard&action=view_v1',wait_until='domcontentloaded');g.wait_for_timeout(1200)
  g.evaluate("fetch('index.php?api_action=ai_chat_clear',{method:'POST'})");g.wait_for_timeout(500)
  g.evaluate("aiChatOpen()");g.wait_for_timeout(700);g.evaluate("document.querySelector('#ai-chat-body').innerHTML=''")
  g.fill('#ai-chat-input','Ligação do ramal 204 com o 217 no dia 22/12 às 12h59');g.click('#ai-chat-send');g.wait_for_selector('.ai-rec-play');g.wait_for_timeout(400)
  g.evaluate("""()=>{let n=1;for(const s of ['.ai-rec-play','.ai-rec-dl']){const e=document.querySelector(s);e.style.position='relative';e.style.outline='2px solid #f43f5e';const k=document.createElement('i');k.textContent=n++;k.style.cssText='position:absolute;top:-13px;right:-9px;background:#f43f5e;color:#fff;font:700 11px/18px sans-serif;width:18px;height:18px;border-radius:50%;text-align:center';e.appendChild(k)}
  document.querySelector('#ai-chat-dialog').style.height='430px'}""")
  g.locator('#ai-chat-dialog').screenshot(path='src/front_api/img/manual/chat-ligacao.png');b.close()
