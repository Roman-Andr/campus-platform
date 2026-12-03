import 'package:dio/dio.dart';

import 'streaming_adapter_native.dart'
    if (dart.library.js_interop) 'streaming_adapter_web.dart';

void useStreamingTransport(Dio dio) {
  dio.httpClientAdapter = streamingAdapter(dio.httpClientAdapter);
  useStreamingTransformer(dio);
}

void useStreamingTransformer(Dio dio) =>
    dio.transformer = _StreamingTransformer();

class _StreamingTransformer extends FusedTransformer {
  @override
  Future<dynamic> transformResponse(
    RequestOptions options,
    ResponseBody responseBody,
  ) {
    // Auth, consent and update interceptors need to read Problem Details
    // for HTTP errors before a streaming endpoint starts its response.
    final decodeProblem =
        options.responseType == ResponseType.stream &&
        !options.validateStatus(responseBody.statusCode);
    return super.transformResponse(
      decodeProblem
          ? options.copyWith(responseType: ResponseType.json)
          : options,
      responseBody,
    );
  }
}
