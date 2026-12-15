const menu = document.querySelector('header details')
document.addEventListener('click',event=>{
  if (!event.target.closest('header summary')) menu.open=false
})
document.addEventListener('keydown',event=>{
  if(event.key==='Escape' && menu.open){
    menu.open=false
    menu.querySelector('summary').focus()
  }
})
