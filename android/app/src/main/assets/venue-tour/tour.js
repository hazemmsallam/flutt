function zoneRect(x,y,w,h){return [{x,y},{x:x+w,y},{x:x+w,y:y+h},{x,y:y+h}];}
function insideZone(points,p){
    let hit=false;
    for(let i=0,j=points.length-1;i<points.length;j=i++){
        const a=points[i],b=points[j];
        if((a.y>p.y)!==(b.y>p.y)&&p.x<(b.x-a.x)*(p.y-a.y)/(b.y-a.y)+a.x)hit=!hit;
    }
    return hit;
}
function rotate(o,x,y){
    const a=o.angle*Math.PI/180,c=Math.cos(a),s=Math.sin(a);
    return {x:o.x+o.w/2+(x-o.w/2)*c-(y-o.h/2)*s,y:o.y+o.h/2+(x-o.w/2)*s+(y-o.h/2)*c};
}
function group(o){
    const path=o.points?o.points.map(([u,v])=>({x:u*o.w,y:v*o.h})):zoneRect(0,0,o.w,o.h);
    const chairs=[...(o.loose||[])],tables=[];
    for(const t of o.manual||[]){
        const label='table:'+t.num;
        tables.push({x:t.x-t.w/2,y:t.y-t.d/2,w:t.w,d:t.d,shape:t.shape,label,
            rotation:t.source.rotationDegrees,display:t.source.label?.replace(/^[A-Z]+:/,'')||String(t.num)});
        for(const seat of t.members)chairs.push({...seat,x:t.x+seat.x,y:t.y+seat.y,rowLabel:label});
    }
    return {o,path,points:path.map(p=>rotate(o,p.x,p.y)),chairs,tables};
}
(async()=>{
    const status=document.getElementById('status');
    try{
        const {openVenue}=await import('./studio-camera.js');
        const {model}=studioFromHall(await (await fetch('layout.json')).json());
        const host=document.getElementById('scene');
        const viewer=openVenue(host,model.W,model.H,model.objects.map(group),rotate);
        document.getElementById('inside3').click();
        status.hidden=true;
        window.addEventListener('pagehide',()=>viewer.dispose(),{once:true});
    }catch(e){
        status.textContent='3D tour unavailable. Return to the seat map.';
        console.error(e.message);
    }
})();
