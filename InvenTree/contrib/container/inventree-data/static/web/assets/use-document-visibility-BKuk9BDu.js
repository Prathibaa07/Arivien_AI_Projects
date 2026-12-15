import{r as e}from"./index-IgIktkoT.js";function o(){const[n,t]=e.useState("visible");return e.useEffect(()=>{t(document.visibilityState);const i=()=>t(document.visibilityState);return document.addEventListener("visibilitychange",i),()=>document.removeEventListener("visibilitychange",i)},[]),n}export{o as u};
//# sourceMappingURL=use-document-visibility-BKuk9BDu.js.map
