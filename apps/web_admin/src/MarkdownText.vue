<script setup lang="ts">
import {computed} from 'vue'
import {marked} from 'marked'
import DOMPurify from 'dompurify'
const props=defineProps<{source?:string}>()
const html=computed(()=>DOMPurify.sanitize(marked.parse(props.source??'',{async:false}),{
 ALLOWED_TAGS:'h1 h2 h3 h4 h5 h6 p ul ol li strong em b i a br hr blockquote code pre table thead tbody tr th td del'.split(' '),
 ALLOWED_ATTR:['href','title'],ALLOW_DATA_ATTR:false,ALLOW_ARIA_ATTR:false,
 ALLOWED_URI_REGEXP:/^(?:https?:|mailto:|#)/i,
}))
</script>
<template><article class="markdown" v-html="html"/></template>
