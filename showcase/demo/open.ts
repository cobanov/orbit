import {ACCEPT, bindDrop, modelSelection} from '../../desktop/src/files.js'
import * as library from '../../desktop/src/library.js'

const input = document.querySelector<HTMLInputElement>('#model-files')!
const button = document.querySelector<HTMLButtonElement>('#drop-model')!
const feedback = document.querySelector<HTMLElement>('.feedback')!
type Selection = Array<{name:string,blob:File}>

function report(message='Could not read the selection. Try choosing a file or ZIP.'){
  feedback.textContent = message
  button.disabled = false
}

async function open(files:Selection){
  if(button.disabled)return
  files = modelSelection(files)
  const main = files[0]
  if(!main)return report('Choose a 3D model or a ZIP, including any textures.')
  button.disabled = true
  feedback.textContent = 'Opening locally…'
  try {
    const name = main.name.split('/').pop().replace(/\.[^.]+$/, '')
    const item = await library.add(name,main,files)
    if(item){
      location.assign('/app/#local='+item.id)
      return
    }
  } catch { /* A private window may not allow IndexedDB. */ }
  // For files over the Recent limit or without disk storage, open the same
  // viewer in memory. The files never become part of a request or URL.
  const frame = Object.assign(document.createElement('iframe'), {
    id:'local-viewer', title:'Orbit', src:'/app/', orbitSelection:files
  })
  history.pushState({viewer:true},'', '/app/')
  document.body.append(frame)
  const wrap=document.querySelector<HTMLElement>('.wrap')!
  wrap.hidden=true
  window.addEventListener('popstate',()=>{
    frame.remove()
    wrap.hidden=false
    report('')
  },{once:true})
}

button.onclick = ()=>{input.value='';input.click()}
input.accept=ACCEPT
input.onchange=()=>{if(input.files?.length)open(Array.from(input.files,blob=>({name:blob.name,blob})))}
bindDrop(open,report)
window.addEventListener('pageshow',()=>report(''))
