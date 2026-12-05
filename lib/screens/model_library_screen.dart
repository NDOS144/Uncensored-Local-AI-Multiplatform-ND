import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../theme/app_colors.dart';
import '../controllers/model_controller.dart';
import '../services/model_manager.dart';
import '../models/ai_model_info.dart';
class ModelLibraryScreen extends StatelessWidget {
 final bool embedded; const ModelLibraryScreen({super.key,this.embedded=false});
 @override Widget build(BuildContext context){final body=_ImportedModelsBody(showBackButton:!embedded);return embedded?body:Scaffold(backgroundColor:context.bg,body:body);}
}
class _ImportedModelsBody extends StatelessWidget {
 final bool showBackButton; const _ImportedModelsBody({required this.showBackButton});
 @override Widget build(BuildContext context){
  final ctrl=Get.find<ModelController>(); final manager=Get.find<ModelManager>();
  return Column(children:[
   Container(padding:EdgeInsets.only(top:showBackButton?MediaQuery.of(context).padding.top:0,left:4,right:4),decoration:BoxDecoration(color:context.bg,border:Border(bottom:BorderSide(color:context.border,width:.5))),
    child:SizedBox(height:52,child:Row(children:[
     if(showBackButton) IconButton(icon:Icon(Icons.arrow_back_rounded,color:context.text),onPressed:Get.back) else const SizedBox(width:12),
     Text('Models',style:TextStyle(fontSize:17,fontWeight:FontWeight.w600,color:context.text)),const Spacer(),
     Material(color:AppColors.accent,borderRadius:BorderRadius.circular(20),child:InkWell(onTap:ctrl.importModelFromFile,borderRadius:BorderRadius.circular(20),
      child:const Padding(padding:EdgeInsets.symmetric(horizontal:14,vertical:8),child:Row(mainAxisSize:MainAxisSize.min,children:[Icon(Icons.add_rounded,size:18,color:Colors.white),SizedBox(width:4),Text('Import',style:TextStyle(fontSize:13,fontWeight:FontWeight.w600,color:Colors.white))])))),
     const SizedBox(width:8)]))),
   Expanded(child:Obx((){
    final imported=ctrl.catalog.where((m)=>m.isCustom).toList();final files=manager.downloadedModels.toList();final names=imported.map((m)=>m.filename).toSet();final loose=files.where((f)=>!names.contains(f)).toList();
    if(imported.isEmpty&&loose.isEmpty)return Center(child:Padding(padding:const EdgeInsets.all(28),child:Column(mainAxisSize:MainAxisSize.min,children:[
     Icon(Icons.folder_open_rounded,size:52,color:context.textD),const SizedBox(height:16),
     Text('Your model library is empty',textAlign:TextAlign.center,style:TextStyle(color:context.text,fontSize:16,fontWeight:FontWeight.w600)),const SizedBox(height:8),
     Text('Import a GGUF model to see it here. Built-in download models are hidden.',textAlign:TextAlign.center,style:TextStyle(color:context.textD,fontSize:13)),const SizedBox(height:18),
     OutlinedButton.icon(onPressed:ctrl.importModelFromFile,icon:const Icon(Icons.add),label:const Text('Import GGUF model'),style:OutlinedButton.styleFrom(foregroundColor:AppColors.accent,side:const BorderSide(color:AppColors.accent)))
    ])));
    return ListView(padding:const EdgeInsets.fromLTRB(16,16,16,24),children:[Text('Imported models',style:TextStyle(color:context.textM,fontSize:13,fontWeight:FontWeight.w600)),const SizedBox(height:12),
     ...imported.map((m)=>_ImportedModelTile(model:m,ctrl:ctrl,active:ctrl.selectedModelFilename.value==m.filename&&ctrl.isModelLoaded)),...loose.map((f)=>_LocalModelTile(filename:f,ctrl:ctrl))]);
   }))),
  ]);
 }
}
class _ImportedModelTile extends StatelessWidget {
 final AiModelInfo model;final ModelController ctrl;final bool active;const _ImportedModelTile({required this.model,required this.ctrl,required this.active});
 @override Widget build(BuildContext context)=>Container(margin:const EdgeInsets.only(bottom:12),padding:const EdgeInsets.all(16),decoration:BoxDecoration(color:context.bgPanel,border:Border.all(color:active?AppColors.accent:context.border),borderRadius:BorderRadius.circular(14)),
 child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
  Row(children:[Icon(Icons.memory_rounded,color:AppColors.accent,size:22),const SizedBox(width:10),Expanded(child:Text(model.name,style:TextStyle(color:context.text,fontSize:15,fontWeight:FontWeight.w600))),if(active)Container(padding:const EdgeInsets.symmetric(horizontal:9,vertical:4),decoration:BoxDecoration(color:AppColors.accent.withOpacity(.16),borderRadius:BorderRadius.circular(20)),child:const Text('ACTIVE',style:TextStyle(color:AppColors.accent,fontSize:10,fontWeight:FontWeight.w700)))]),
  const SizedBox(height:8),Text(model.filename,maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:context.textD,fontSize:12)),const SizedBox(height:14),
  SizedBox(width:double.infinity,child:ElevatedButton(onPressed:active?null:()=>ctrl.loadModel(model.filename),style:ElevatedButton.styleFrom(backgroundColor:AppColors.accent,foregroundColor:Colors.white),child:Text(active?'Currently Active':'Switch to this model'))),
  Align(alignment:Alignment.centerRight,child:TextButton.icon(onPressed:()=>Get.dialog(AlertDialog(backgroundColor:context.bgPanel,title:Text('Remove model?',style:TextStyle(color:context.text)),content:Text('Remove this model and delete its imported file?',style:TextStyle(color:context.textM)),actions:[TextButton(onPressed:Get.back,child:const Text('Cancel')),TextButton(onPressed:(){ctrl.deleteCustomModel(model);Get.back();},child:const Text('Remove',style:TextStyle(color:AppColors.red)))])),icon:const Icon(Icons.delete_outline,size:17),label:const Text('Remove'),style:TextButton.styleFrom(foregroundColor:AppColors.red)))
 ]));
}
class _LocalModelTile extends StatelessWidget {final String filename;final ModelController ctrl;const _LocalModelTile({required this.filename,required this.ctrl});@override Widget build(BuildContext context)=>Container(margin:const EdgeInsets.only(bottom:12),padding:const EdgeInsets.all(16),decoration:BoxDecoration(color:context.bgPanel,border:Border.all(color:context.border),borderRadius:BorderRadius.circular(14)),child:Row(children:[Icon(Icons.insert_drive_file_outlined,color:AppColors.accent),const SizedBox(width:10),Expanded(child:Text(filename,maxLines:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:context.text,fontSize:13))),TextButton(onPressed:()=>ctrl.loadModel(filename),child:const Text('Load'))]));}
