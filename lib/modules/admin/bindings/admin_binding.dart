import 'package:get/get.dart';
import '../controllers/admin_controller.dart';
import '../repositories/admin_repository.dart';
import '../services/admin_remote_service.dart';

class AdminBinding extends Bindings {
  @override
  void dependencies() {
    if (!Get.isRegistered<AdminRemoteService>()) {
      Get.lazyPut<AdminRemoteService>(() => AdminRemoteService());
    }
    if (!Get.isRegistered<AdminRepository>()) {
      Get.lazyPut<AdminRepository>(
        () => AdminRepository(remoteService: Get.find<AdminRemoteService>()),
      );
    }
    Get.lazyPut<AdminController>(
      () => AdminController(repository: Get.find<AdminRepository>()),
    );
  }
}
