// Load explicit geometry, not a best-guess grid. Original slots survive moves and renames.
function studioFromHall(layout){
    const objects=[],slots={sections:[],layoutObjects:[],seats:[]};
    let next=0;
    function make(kind,name,x,y,w,h,extra={}){
        const o={kind,name,x,y,w,h,id:next++,angle:0,color:'#475268',pattern:'flat',rows:1,cols:1,count:1,chairs:6,bend:0,...extra};
        objects.push(o);
        return o;
    }
    function polygon(kind,name,points,extra){
        const xs=points.map(p=>p.x),ys=points.map(p=>p.y);
        const x=Math.min(...xs),y=Math.min(...ys),w=Math.max(1,Math.max(...xs)-x),h=Math.max(1,Math.max(...ys)-y);
        return make(kind,name,x,y,w,h,{...extra,points:points.map(p=>[(p.x-x)/w,(p.y-y)/h])});
    }
    if(layout.stagePoints?.length)polygon('stage','Stage',layout.stagePoints,{color:'#30364c'});
    const groups=layout.sections.map((section,i)=>({section,i,seats:[],tables:[]}));
    const loose={seats:[],tables:[]};
    layout.seats.forEach((seat,i)=>{
        const group=groups.find(g=>seat.sectionKey && g.section.clientKey===seat.sectionKey)
            ||groups.find(g=>!seat.sectionKey && g.section.name===seat.sectionName);
        (group||loose).seats.push({...seat,slotKey:'old-seat:'+i});
        slots.seats.push('old-seat:'+i);
    });
    function contains(points,x,y){
        let hit=false;
        for(let i=0,j=points.length-1;i<points.length;j=i++){
            const a=points[i],b=points[j];
            if((a.y>y)!==(b.y>y)&&x<(b.x-a.x)*(y-a.y)/(b.y-a.y)+a.x)hit=!hit;
        }
        return hit;
    }
    layout.layoutObjects.forEach((t,i)=>{
        const slotKey='old-object:'+i;
        slots.layoutObjects.push(slotKey);
        if(t.objectType!=='TABLE'){
            make('gate',t.label||t.objectType,t.layoutX,t.layoutY,t.layoutWidth,t.layoutDepth,
                {angle:t.rotationDegrees,source:{...t,slotKey}});
            return;
        }
        const x=t.layoutX+t.layoutWidth/2,y=t.layoutY+t.layoutDepth/2;
        const group=groups.find(g=>contains(g.section.points||[],x,y));
        const matching=[...groups,loose].filter(g=>t.label&&g.seats.some(s=>s.rowLabel===t.label));
        (group||(matching.length===1?matching[0]:loose)).tables.push({...t,slotKey});
    });
    if(loose.tables.length||loose.seats.length)groups.push(loose);
    for(const group of groups){
        const {section,seats,tables}=group;
        const corners=[...seats,...tables].flatMap(t=>[{x:t.layoutX,y:t.layoutY},
            {x:t.layoutX+t.layoutWidth,y:t.layoutY+(t.layoutHeight??t.layoutDepth)}]);
        const bounded=section?.points?.length>=3;
        const points=bounded?section.points:corners.length?corners:[{x:0,y:0},{x:layout.layoutWidth,y:layout.layoutHeight}];
        const o=polygon('section',section?.name||'Unassigned',points,{
            color:/^#[0-9a-f]{6}$/i.test(section?.color)?section.color:'#64748b',
            imported:true,unassigned:!section,source:section,manual:[],loose:[],pattern:'rect'
        });
        if(!bounded)delete o.points;
        if(section)slots.sections.push('s'+o.id);
        const linked=new Map();
        for(const [i,t] of tables.entries()){
            const spec={num:i+1,source:t,shape:t.shape,x:t.layoutX+t.layoutWidth/2-o.x,y:t.layoutY+t.layoutDepth/2-o.y,
                w:t.layoutWidth,d:t.layoutDepth,size:12,count:0,members:[]};
            o.manual.push(spec);
            if(t.label)linked.set(t.label,linked.has(t.label)?null:spec);
        }
        // Older maps display "9" on the table and use e.g. "B9" for the row.
        // Never infer across sections or where more than one row shares that suffix.
        const aliases=new Map();
        if(section)for(const row of new Set(seats.map(s=>s.rowLabel))){
            const number=/^[^0-9]+([0-9]+)$/.exec(row)?.[1];
            if(number&&linked.has(number))aliases.set(number,aliases.has(number)?null:row);
        }
        for(const [number,row] of aliases){
            if(row&&!linked.has(row)&&!seats.some(s=>s.rowLabel===number))linked.set(row,linked.get(number));
        }
        for(const seat of seats){
            const spec=linked.get(seat.rowLabel);
            const s={source:seat,label:seat.label,rowLabel:seat.rowLabel,c:seat.seatNumber,
                x:seat.layoutX-o.x,y:seat.layoutY-o.y,w:seat.layoutWidth,h:seat.layoutHeight,rotation:seat.rotationDegrees};
            if(spec){
                s.x-=spec.x;s.y-=spec.y;
                spec.members.push(s);spec.size=s.w;spec.count++;
            }else o.loose.push(s);
        }
        for(const spec of o.manual){
            const bearing=s=>(Math.atan2(s.x+s.w/2,-s.y-s.h/2)+2*Math.PI)%(2*Math.PI);
            spec.members.sort((a,b)=>bearing(a)-bearing(b));
        }
    }
    return {model:{objects,W:layout.layoutWidth,H:layout.layoutHeight,autoRoom:false,next},index:studioIndex(layout,slots)};
}

// A V2 model is reusable only while its flattened layout matches this hall.
function studioSignature(layout) {
    const sorted = values => values.map(v => JSON.stringify(v)).sort();
    const geometry = s => [s.layoutX,s.layoutY,s.layoutWidth,s.rotationDegrees];
    const points = list => (list||[]).map(p => [p.x,p.y]);
    return JSON.stringify([layout.layoutWidth,layout.layoutHeight,points(layout.stagePoints),
        sorted(layout.sections.map(s=>[s.name,s.bookingMode,s.capacity,s.shapeKind,s.color,points(s.points)])),
        sorted(layout.seats.map(s=>[s.label,s.rowLabel,s.rowIndex,s.seatNumber,s.sectionName,s.layoutHeight,...geometry(s)])),
        sorted(layout.layoutObjects.map(t=>[t.objectType,t.shape,t.label,t.layoutDepth,t.layoutZ,t.objectHeight,...geometry(t)]))]);
}

function studioItemKey(list,item){
    if(list==='sections')return item.name;
    if(list==='layoutObjects')return JSON.stringify([item.objectType,item.label,item.layoutX,item.layoutY]);
    return item.label;
}

// Labels may change. Match each physical slot to its previous label before looking up server IDs.
function linkStudioIds(previous, current, draft, slots) {
    draft.sourceHallId=current.sourceHallId;
    for(const list of ['sections','seats','layoutObjects']){
        const key=item=>studioItemKey(list,item);
        const byKey=new Map(current[list].map(item=>[key(item),item]));
        if(byKey.size!==current[list].length)throw Error('Ambiguous layout labels. Use the original editor.');
        draft[list].forEach((item,i)=>{
            const old=byKey.get(previous[list][slots[list][i]]);
            if(!old)return;
            item.id=old.id;
            if(list==='sections'){
                item.currency=old.currency;
                if(old.capacity!==undefined)item.capacity=old.capacity;
                if(old.bookingMode)item.bookingMode=old.bookingMode;
                item.serviceFeePerTicket=old.serviceFeePerTicket;
            }
        });
    }
}
function studioIndex(draft,slots){
    const index={};
    for(const list of ['sections','seats','layoutObjects']){
        index[list]=Object.fromEntries(draft[list].map((item,i)=>[slots[list][i],
            studioItemKey(list,item)]));
        if(Object.keys(index[list]).length!==draft[list].length)throw Error('Duplicate physical slot.');
    }
    return index;
}
if(typeof module!=='undefined')module.exports={studioFromHall,studioSignature,linkStudioIds,studioIndex};
