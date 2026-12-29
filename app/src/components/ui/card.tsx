import * as React from 'react';import {cn} from '@/lib/utils'
export const Card=({className,...p}:React.HTMLAttributes<HTMLDivElement>)=><div className={cn('rounded-3xl border border-zinc-800 bg-zinc-900/70 backdrop-blur shadow-xl',className)} {...p}/>
export const CardContent=({className,...p}:React.HTMLAttributes<HTMLDivElement>)=><div className={cn('p-5',className)} {...p}/>
