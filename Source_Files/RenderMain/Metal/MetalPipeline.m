//
//  MetalPipeline.m
//  AlephOne
//
//  Created by Aanand Prasad on 07/09/2026.
//

#import "MetalPipeline.h"

@implementation MetalPipeline
{
	uint64_t signalValue;
	BOOL isRunning;
}

-(instancetype)init {
	if (self = [super init]) {
		signalValue = 0;
		isRunning = false;
	}
	return self;
}

- (id<MTLRenderPipelineState>) renderPipelineStateWithVertexFunction:(NSString*)vertexFunctionName
													fragmentFunction:(NSString*)fragmentFunctionName
															   label:(NSString*)label
														 pixelFormat:(MTLPixelFormat)pixelFormat
{
	NSError *error;
	id<MTL4Compiler> compiler = [_device newCompilerWithDescriptor:[MTL4CompilerDescriptor new]
															error:&error];
	
	if (error) {
		NSLog(@"%@", error);
		return nil;
	}

	MTL4LibraryFunctionDescriptor *vertexFunction = [MTL4LibraryFunctionDescriptor new];
	vertexFunction.library = _defaultLibrary;
	vertexFunction.name = vertexFunctionName;
	
	MTL4LibraryFunctionDescriptor *fragmentFunction = [MTL4LibraryFunctionDescriptor new];
	fragmentFunction.library = _defaultLibrary;
	fragmentFunction.name = fragmentFunctionName;
	
	MTL4RenderPipelineDescriptor *descriptor = [MTL4RenderPipelineDescriptor new];
	descriptor.label = label;
	descriptor.vertexFunctionDescriptor = vertexFunction;
	descriptor.fragmentFunctionDescriptor = fragmentFunction;
	
	MTL4RenderPipelineColorAttachmentDescriptor *colorAttachment = descriptor.colorAttachments[0];
	colorAttachment.pixelFormat = pixelFormat;
	
	id<MTLRenderPipelineState> state = [compiler newRenderPipelineStateWithDescriptor:descriptor
																  compilerTaskOptions:nil
																				error:&error];
	if (error) {
		NSLog(@"%@", error);
		return nil;
	}
	
	return state;
}

- (id<MTLFunction>) intersectionFunctionWithName:(NSString *)functionName {
	NSError *error;

	MTLIntersectionFunctionDescriptor *intersectionFuncDesc = [MTLIntersectionFunctionDescriptor new];
	intersectionFuncDesc.name = functionName;
	
	id<MTLFunction> intersectionFunction = [_defaultLibrary newIntersectionFunctionWithDescriptor:intersectionFuncDesc
																							error:&error];
	
	if (error) {
		NSLog(@"%@", error);
	}
	
	return intersectionFunction;
}

- (id<MTLComputePipelineState>) computePipelineWithFunctionName:(NSString*)functionName label:(NSString *)label {
	NSError *error;
	id<MTLFunction> function = [_defaultLibrary newFunctionWithName:functionName];
	
	MTLComputePipelineDescriptor *desc = [MTLComputePipelineDescriptor new];
	desc.computeFunction = function;
	desc.label = label;
	
	id<MTLComputePipelineState> state = [_device newComputePipelineStateWithDescriptor:desc
																			   options:MTLPipelineOptionNone
																			reflection:nil
																				 error:&error];
	if (error) {
		NSLog(@"%@", error);
	}
	
	return state;
}

- (id<MTLComputePipelineState>) computePipelineWithFunction:(id<MTLFunction>)function
									   intersectionFunction:(id<MTLFunction>)intersectionFunction
													  label:(NSString *)label
{
	NSError *error;

	MTLLinkedFunctions *linkedFunctions = [MTLLinkedFunctions new];
	linkedFunctions.functions = @[ intersectionFunction ];

	MTLComputePipelineDescriptor *pipelineDesc = [MTLComputePipelineDescriptor new];
	pipelineDesc.computeFunction = function;
	pipelineDesc.linkedFunctions = linkedFunctions;
	pipelineDesc.maxCallStackDepth = 4;
	pipelineDesc.label = label;
	
	id<MTLComputePipelineState> pipelineState = [_device newComputePipelineStateWithDescriptor:pipelineDesc
																					   options:MTLPipelineOptionNone
																					reflection:nil
																						 error:&error];
	
	if (!pipelineState) {
		NSLog(@"%@", error);
		return nil;
	}

	return pipelineState;
}

- (id<MTLIntersectionFunctionTable>) intersectionFunctionTableForPipelineState:(id<MTLComputePipelineState>)pipelineState
														  intersectionFunction:(id<MTLFunction>)intersectionFunction
																		 label:(NSString*)label
{
	MTLIntersectionFunctionTableDescriptor *intersectionFuncTableDesc = [MTLIntersectionFunctionTableDescriptor intersectionFunctionTableDescriptor];
	intersectionFuncTableDesc.functionCount = 1;
	
	id<MTLIntersectionFunctionTable> intersectionFunctionTable = [pipelineState newIntersectionFunctionTableWithDescriptor:intersectionFuncTableDesc];
	if (!intersectionFunctionTable) {
		NSLog(@"Failed to create intersection function table");
		return nil;
	}
	intersectionFunctionTable.label = label;

	id<MTLFunctionHandle> intersectionFunctionHandle = [pipelineState functionHandleWithFunction:intersectionFunction];
	if (!intersectionFunctionHandle) {
		NSLog(@"Failed to get function handle");
		return nil;
	}
	
	[intersectionFunctionTable setFunction:intersectionFunctionHandle atIndex:0];

	return intersectionFunctionTable;
}

-(id<MTL4ComputeCommandEncoder>) createComputeCommandEncoderForPipeline:(id<MTLComputePipelineState>)pipelineState
																  label:(NSString*)label
{
	id<MTL4ComputeCommandEncoder> encoder = [_commandBuffer computeCommandEncoder];
	if (!encoder) {
		NSLog(@"Failed to create encoder for '%@'", label);
		return nil;
	}
	encoder.label = label;
	[encoder setComputePipelineState:pipelineState];
	return encoder;
}

-(MTLSize) getThreadsPerThreadgroupForPipeline:(id<MTLComputePipelineState>)pipelineState {
	NSUInteger w = pipelineState.threadExecutionWidth;
	NSUInteger h = pipelineState.maxTotalThreadsPerThreadgroup / w;
	return MTLSizeMake( w, h, 1 );
}

- (void) begin {
	assert(!isRunning);
	isRunning = true;
	[_commandBuffer beginCommandBufferWithAllocator:_commandAllocator];
}

- (void) end {
	uint64_t nextSignalValue = signalValue + 1;

	[_commandBuffer endCommandBuffer];
	[_commandQueue commit:&_commandBuffer count:1];
	[_commandQueue signalEvent:_sharedEvent value:nextSignalValue];

	BOOL success = [_sharedEvent waitUntilSignaledValue:nextSignalValue timeoutMS:5000];
	if (!success) {
		NSLog(@"MetalPipeline timed out waiting for event value %llu", nextSignalValue);
		abort();
	}

	[_commandAllocator reset];

	signalValue = nextSignalValue;
	isRunning = false;
}

-(MetalArgumentPair*)argumentPairWithFunction:(id<MTLFunction>)function bufferIndex:(NSUInteger)bufferIndex label:(NSString *)label residencySet:(id<MTLResidencySet>)residencySet {
	return [[MetalArgumentPair alloc] initWithPipeline:self function:function bufferIndex:bufferIndex label:label residencySet:residencySet];
}

@end

@implementation MetalArgumentPair
{
	id<MTLResidencySet> _residencySet;
}

-(instancetype)initWithPipeline:(MetalPipeline *)pipeline
					   function:(id<MTLFunction>)function
					bufferIndex:(NSUInteger)bufferIndex
						  label:(NSString *)label
				   residencySet:(id<MTLResidencySet>)residencySet
{
	if (self = [super init]) {
		_argumentEncoder = [function newArgumentEncoderWithBufferIndex:bufferIndex];
		_argumentEncoder.label = [NSString stringWithFormat:@"%@.argumentEncoder", label];
		
		_argumentBuffer = [pipeline.device newBufferWithLength:_argumentEncoder.encodedLength options:MTLResourceStorageModeShared];
		_argumentBuffer.label = [NSString stringWithFormat:@"%@.argumentBuffer", label];
		
		[_argumentEncoder setArgumentBuffer:_argumentBuffer offset:0];
		
		_residencySet = residencySet;
		[_residencySet addAllocation:_argumentBuffer];
	}
	return self;
}

-(void)dealloc {
	if (_residencySet) {
		[_residencySet removeAllocation:_argumentBuffer];
	}
}

@end
