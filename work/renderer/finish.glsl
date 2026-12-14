// Applied before the painted face. Mask probes must retain exact eye channels.
if(finishID>.5 && eyePass!=1.){
 vec3 H=normalize(keyLight+vec3(0.,0.,1.));
 float specular=max(0.,dot(n,H));
 float lit=max(0.,dot(n,keyLight));
 float edge=pow(1.-clamp(n.z,0.,1.),3.);
 float rock=finishID>1.5 ? filteredPigment(stone,15.,footprint) : 0.;
 float vein=0.;
 if((finishID==3. || finishID==4.) && feel.z>.5 && feel.z<1.5)
   vein=clamp(length(surfaceInk(vec3(0.),inkPosition,max(footprint,pixel)))/max(length(color1),.01),0.,1.);
 vec3 white=vec3(1.,.986,.945);
 if(finishID<1.5){
   pigment=mix(pigment,vec3(dot(pigment,vec3(.3,.6,.1))),.24);
   pigment=pigment*(.88+.14*lit+.055*grit+.077*dust)+white*(.056+.028*edge);
 }else if(finishID<2.5){
   pigment*=vec3(.88,.95,.95)*(.97+.04*rock);
   pigment=mix(pigment,vec3(.91,.975,.97),.22*pow(specular,9.)+.085*edge);
   pigment+=.065*pow(specular,46.);
 }else if(finishID<3.5){
   float crystal=filteredPigment(stone,79.,footprint);
   float haze=feel.z>.5 && feel.z<1.5 ? surfaceInk(vec3(0.),inkPosition,.063).g : 0.;
   pigment=mix(pigment,vec3(.80,.89,.92),.17+.13*rock+.2*edge);
   pigment=mix(pigment,white,clamp(.58*vein+.36*haze+.15*edge,0.,.95));
   pigment+=vec3(.75,.90,1.)*(.042*crystal+.13*pow(specular,20.)+.115*smoothstep(.57,.87,crystal)*lit);
 }else if(finishID<4.5){
   float pits=filteredPigment(stone,24.,footprint)+.15*grit;
   float rim=smoothstep(.37,.52,pits)*(1.-smoothstep(.52,.62,pits));
   float pore=smoothstep(.48,.71,pits);
   pigment=mix(pigment,vec3(.29,.275,.27),.57)*(.71+.13*grit+.15*dust+.095*rock);
   pigment*=1.-.64*pore;
   pigment+=vec3(.076*rim*lit+.08*vein);
 }else{
   float film=smoothstep(-.85,.47,cloud+.29*rock+.09*grit);
   pigment*=mix(vec3(.63,.74,.76),vec3(.43,.60,.65),film);
   vec3 ref=reflect(vec3(0.,0.,-1.),n);
   float strip=(1.-smoothstep(.07,.22,abs(ref.y-.53+.12*ref.x+.045*rock)))*(1.-smoothstep(.16,.82,abs(ref.x+.25)));
   float shine=.48*strip+.41*pow(specular,72.)+.19*pow(specular,8.);
   pigment=mix(pigment,vec3(.89,.96,1.),clamp((.3+.7*film)*shine+.22*edge,0.,.93));
 }
}
